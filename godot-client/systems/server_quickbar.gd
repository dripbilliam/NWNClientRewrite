extends PanelContainer

signal request(message: Dictionary)
signal rendered
signal quickbar_position_changed(bank: int, value: Vector2)
signal spellbook_requested
signal inventory_requested
signal character_requested
signal map_requested
signal journal_requested
signal level_requested
signal options_requested
signal assignment_requested(index: int, point: Vector2)
const Slot = preload("res://systems/spell_slot.gd")
const Numbers = preload("res://systems/native_data/game_numbers.gd")
const Images = preload("res://systems/runtime_image.gd")
const Bindings = preload("res://systems/native_key_bindings.gd")

class AlloySlot extends Slot:
	var shortcut_caption := ""
	var native_hit: Callable

	func _has_point(at: Vector2) -> bool:
		return is_visible_in_tree() and native_hit.is_valid() and native_hit.call(get_global_transform_with_canvas() * at)

var alloy_quickbar := false
var suppress_chords: Callable
var quickbar_id := -1
var shortcut_input_admitted := false
var page := 0
var shown_page := 0
var visible_banks: Array[int] = [0]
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
var hover_bind_active := false
var hover_bind_button: Button
var compass: Label
var compass_delay := 0.0
var selected_index := -1
var rows: Array = []
var buttons: Dictionary = {}
var pages: Array[Button] = []
var cells: Control
var caption: Label
var clear: Button
var textures: Dictionary = {}
var secondary_textures: Dictionary = {}
var record_valid: Callable
var inventory_valid: Callable
var radial_valid: Callable
var level_button: Button
var native_skin
var retained_item_icons:=false
var admission_check: Callable
var key_bindings
# Explicit owner selection. The installed GuiPass model is a single locked
# strip. All adjustable layouts use CX's QuickbarService as one group.
func custom_quickbar() -> bool:
	if not alloy_quickbar: return false
	if not quickbar_position_locked or quickbar_bank_count != 1 or quickbar_hover_bind \
			or not is_equal_approx(quickbar_scale, 1.0) or quickbar_spacing != 0.0: return true
	if quickbar_position.x >= 0.0 and quickbar_position.y >= 0.0: return true
	for value: Vector2 in quickbar_positions.values():
		if value.x >= 0.0 and value.y >= 0.0: return true
	return false

func extra_art_ready() -> bool:
	return not admission_check.is_valid() or bool(admission_check.call())
func set_key_bindings(value) -> void:
	cancel_hover_binding()
	if is_instance_valid(key_bindings) and key_bindings.changed.is_connected(binding_changed): key_bindings.changed.disconnect(binding_changed)
	key_bindings=value
	if is_instance_valid(key_bindings): key_bindings.changed.connect(binding_changed)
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
	if not quickbar_hover_bind or quickbar_hidden: cancel_hover_binding()
	if not is_instance_valid(cells): return
	update_bind_button()
	if not alloy_quickbar: update_compass_visibility()
	if quickbar_id >= 0 and (was_custom != custom_quickbar() or (refresh_layout and not quickbar_hidden)): render(shown_page)
	elif refresh_placement: place()
	if quickbar_hidden or not is_instance_valid(native_skin): admit_shortcuts()
	else: native_skin.try_admit()

func admit_shortcuts() -> void:
	if quickbar_id < 0: return
	if alloy_quickbar and get_window().mode == Window.MODE_MINIMIZED:
		shortcut_input_admitted = false
		hide()
		return
	if quickbar_hidden:
		hide()
		shortcut_input_admitted = true
	else:
		show()
		shortcut_input_admitted = is_visible_in_tree()

func update_bind_button() -> void:
	if not is_instance_valid(hover_bind_button): return
	hover_bind_button.visible = quickbar_hover_bind and not quickbar_hidden
	hover_bind_button.text = "Cancel bind" if hover_bind_active else "Bind keys"
	hover_bind_button.tooltip_text = "Hover a slot and press a key. Backspace clears it. Esc cancels." if hover_bind_active else "Bind a key to a quickbar slot"

func cancel_hover_binding() -> void:
	if not hover_bind_active: return
	hover_bind_active = false
	if is_instance_valid(key_bindings): key_bindings.set_gameplay_shortcuts_suspended(false)
	update_bind_button()

func toggle_hover_binding() -> void:
	if hover_bind_active:
		cancel_hover_binding()
	elif quickbar_hover_bind and is_visible_in_tree() and is_instance_valid(key_bindings) and not key_bindings.blocked() and key_bindings.pending.is_empty():
		hover_bind_active = true
		key_bindings.set_gameplay_shortcuts_suspended(true)
		update_bind_button()

func hovered_slot() -> int:
	var hovered := get_viewport().gui_get_hovered_control()
	while hovered != null and hovered != self:
		var index := int(hovered.get_meta("quickbar_slot", -1))
		if buttons.get(index) == hovered and hovered.is_visible_in_tree(): return index
		hovered = hovered.get_parent_control()
	return -1

func handle_hover_binding(event: InputEventKey) -> void:
	if Bindings.physical(event) == KEY_ESCAPE:
		cancel_hover_binding()
		return
	var index := hovered_slot()
	var value := Bindings.chord(event)
	if index < 0 or int(value.key) == 0 or not Bindings.valid_chord(value): return
	cancel_hover_binding()
	var ticket: int = key_bindings.begin()
	var clear_slot: bool = value.key == KEY_BACKSPACE and value.modifiers == 0
	var assigned: bool = key_bindings.unbind("hotbar", index, ticket) if clear_slot else key_bindings.assign("hotbar", index, value, ticket)
	if not assigned or not key_bindings.commit(ticket):
		var failure: String = key_bindings.failure
		key_bindings.retire()
		hover_bind_button.tooltip_text = failure if not failure.is_empty() else "The binding could not be saved"

func setup_compass() -> void:
	var host := get_parent() as Control
	if host == null: return
	compass = Label.new()
	compass.name = "QuickbarCompass"
	compass.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	compass.mouse_filter = Control.MOUSE_FILTER_IGNORE
	compass.add_theme_color_override("font_shadow_color", Color.BLACK)
	compass.add_theme_constant_override("shadow_offset_x", 1)
	compass.add_theme_constant_override("shadow_offset_y", 1)
	compass.hide()
	host.add_child(compass)
	compass.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_RIGHT)
	compass.offset_left = -128.0
	compass.offset_top = -76.0
	compass.offset_right = -12.0

func update_compass_visibility() -> void:
	if not is_instance_valid(compass): return
	var enabled := quickbar_show_compass and quickbar_id >= 0
	if not enabled:
		compass.hide()
		compass.text = ""
	compass_delay = 0.0
	set_process(enabled)

func _process(delta: float) -> void:
	compass_delay -= delta
	if compass_delay > 0.0: return
	compass_delay = 0.1
	var camera := get_viewport().get_camera_3d()
	if not is_instance_valid(camera):
		compass.hide()
		return
	var back := camera.global_basis.z
	if Vector2(back.x, back.z).length_squared() <= 0.000001:
		compass.hide()
		return
	var bearing := roundi(fposmod(rad_to_deg(atan2(-back.x, back.z)), 360.0)) % 360
	var direction: String = ["N", "NE", "E", "SE", "S", "SW", "W", "NW"][roundi(bearing / 45.0) % 8]
	var heading := "%s %03d°" % [direction, bearing]
	if compass.text != heading: compass.text = heading
	compass.show()

func hud_layout_snapshot() -> Dictionary:
	return {"banks":quickbar_bank_count, "side_by_side":quickbar_side_by_side, "scale":quickbar_scale,
		"placement":quickbar_position, "positions":quickbar_positions.duplicate(), "hidden":quickbar_hidden}

func set_hud_quickbar_layout(value: Dictionary) -> void:
	if _hud_layout_base.is_empty():
		_hud_layout_base = [quickbar_bank_count, quickbar_side_by_side, quickbar_scale, quickbar_lock_slots,
			quickbar_position_locked, quickbar_position, quickbar_positions.duplicate(), quickbar_labels_always]
	if _hud_layout_extras.is_empty():
		_hud_layout_extras = [quickbar_hover_bind, quickbar_spacing, quickbar_hidden, quickbar_hidden_bindings, quickbar_show_compass]
	if value.is_empty() and hud_layout_override.is_empty(): return
	hud_layout_override = value.duplicate(true)
	if is_instance_valid(native_skin): native_skin.dragging_bank = -1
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
	var next_count := clampi(banks, 1, 3)
	var layout_changed := quickbar_bank_count != next_count or (next_count > 1 and quickbar_side_by_side != side_by_side) or quickbar_lock_slots != lock_slots
	var placement_changed := quickbar_scale != scale_value or quickbar_position_locked != lock_position or quickbar_position != placement or quickbar_positions != positions
	var labels_changed := quickbar_labels_always != labels_always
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
		else: visible_banks = banks_for(shown_page)
	else:
		if labels_changed and quickbar_id >= 0 and is_instance_valid(cells):
			if is_instance_valid(native_skin) and native_skin.layout_ready: native_skin.refresh_key_labels()
			else: render(shown_page)
		if placement_changed and is_instance_valid(cells): place()

func banks_for(index: int) -> Array[int]:
	if custom_quickbar(): return [] # Only CX chooses the displayed sets.
	match quickbar_bank_count:
		3:
			if quickbar_side_by_side: return [0, 1, 2]
			return [2, 1, 0]
		2:
			var other := 2 if index == 2 else 0
			if quickbar_side_by_side: return [other, 1]
			return [1, other]
	return [index]

func set_shown_page(index: int) -> void:
	if custom_quickbar() or index == shown_page: return
	if quickbar_hidden:
		shown_page = index
		return
	if banks_for(index) == visible_banks:
		shown_page = index
		for i in pages.size(): pages[i].disabled = i == index
	else:
		render(index)

func setup() -> void:
	if alloy_quickbar:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		add_theme_stylebox_override("panel", StyleBoxEmpty.new())
		cells = Control.new()
		cells.mouse_filter = Control.MOUSE_FILTER_IGNORE
		add_child(cells)
		_finish_setup(cells)
		return
	var outer := VBoxContainer.new()
	add_child(outer)
	var navigation := HBoxContainer.new()
	outer.add_child(navigation)
	for index in 3:
		var button := Button.new()
		button.text = str(index + 1)
		button.focus_mode = Control.FOCUS_NONE
		button.pressed.connect(func():
			page = index
			set_shown_page(index))
		navigation.add_child(button)
		pages.append(button)
	var book := Button.new()
	book.text = "Spellbook · B"
	book.focus_mode = Control.FOCUS_NONE
	book.pressed.connect(func(): spellbook_requested.emit())
	navigation.add_child(book)
	for definition in [["Inventory · I", "inventory"], ["Character · C", "character"], ["Map · M", "map"], ["Journal · J", "journal"], ["Options", "options"]]:
		var button := Button.new()
		button.text = definition[0]
		button.focus_mode = Control.FOCUS_NONE
		button.pressed.connect(func():
			if definition[1] == "inventory": inventory_requested.emit()
			elif definition[1] == "character": character_requested.emit()
			elif definition[1] == "map": map_requested.emit()
			elif definition[1] == "journal": journal_requested.emit()
			else: options_requested.emit())
		navigation.add_child(button)
	clear = Button.new()
	clear.text = "Clear selected slot"
	clear.focus_mode = Control.FOCUS_NONE
	clear.pressed.connect(func():
		if selected_index >= 0:
			request.emit({"kind": "quickbar-clear", "quickbarId": quickbar_id, "index": selected_index}))
	navigation.add_child(clear)
	level_button = Button.new(); level_button.text = "Level Up"; level_button.focus_mode = Control.FOCUS_NONE; level_button.pressed.connect(func(): level_requested.emit()); navigation.add_child(level_button); level_button.hide()
	caption = Label.new()
	caption.add_theme_font_size_override("font_size", 12)
	navigation.add_child(caption)
	var grid := GridContainer.new()
	grid.columns = 12
	cells = grid
	outer.add_child(cells)
	_finish_setup(navigation)

func _finish_setup(navigation: Control) -> void:
	if not alloy_quickbar:
		hover_bind_button = Button.new()
		hover_bind_button.focus_mode = Control.FOCUS_NONE
		hover_bind_button.pressed.connect(toggle_hover_binding)
		navigation.add_child(hover_bind_button)
		update_bind_button()
		setup_compass()
	set_process(false)
	get_viewport().size_changed.connect(place)
	get_viewport().gui_focus_changed.connect(func(control):
		if control is LineEdit or control is TextEdit or (is_instance_valid(control) and control.get_meta(&"alloy_edit", false)):
			cancel_hover_binding())
	visibility_changed.connect(func():
		if quickbar_id >= 0 and is_visible_in_tree(): shortcut_input_admitted = true
		else: cancel_hover_binding())
	reset()

func reset() -> void:
	quickbar_id = -1
	shortcut_input_admitted = false
	cancel_hover_binding()
	if not alloy_quickbar: update_compass_visibility()
	selected_index = -1
	page = 0
	shown_page = page
	visible_banks = banks_for(page)
	rows.clear()
	clear_slot_buttons()
	textures.clear()
	secondary_textures.clear()
	if is_instance_valid(native_skin): native_skin.keys.clear()
	if is_instance_valid(level_button): level_button.hide()
	hide()

func clear_slot_buttons() -> void:
	for button in buttons.values():
		if not is_instance_valid(button): continue
		var parent: Node = button.get_parent()
		if parent != null: parent.remove_child(button)
		button.queue_free()
	buttons.clear()

func blocks_pointer(point: Vector2) -> bool:
	if not is_visible_in_tree(): return false
	if alloy_quickbar: return is_instance_valid(native_skin) and native_skin.blocks_pointer(point)
	if is_instance_valid(native_skin) and native_skin.layout_ready: return native_skin.blocks_pointer(point)
	return get_global_rect().has_point(point)

func place() -> void:
	if is_instance_valid(native_skin) and native_skin.layout_ready:
		native_skin.place(); return
	if alloy_quickbar: return
	position = Vector2(maxf(0, (get_viewport_rect().size.x - size.x) / 2), maxf(0, get_viewport_rect().size.y - size.y - 8))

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
		if alloy_quickbar or not buttons.has(index): continue
		var button = buttons[index]
		button.counter.text = Numbers.text(next.uses, "")
		button.modulate.a = 1.0 if next.enabled or next.empty else 0.5
	return true

func receive(message: Dictionary) -> void:
	if message.kind == "quickbar-icon":
		if alloy_quickbar: return
		if int(message.quickbarId) == quickbar_id:
			var index:=int(message.index)
			if retained_item_icons and index>=0 and index<rows.size() and bool(rows[index].get("itemIcon",false)): return
			var images: Dictionary = secondary_textures if message.get("secondary", false) else textures
			images[int(message.index)] = Images.png(str(message.image), 512)
			if buttons.has(int(message.index)):
				if message.get("secondary", false): buttons[int(message.index)].secondary_image.texture = images[int(message.index)]
				else: buttons[int(message.index)].image.texture = images[int(message.index)]
	elif message.kind == "quickbar-view":
		shortcut_input_admitted = false
		cancel_hover_binding()
		if is_instance_valid(native_skin):
			hide()
			if not alloy_quickbar: native_skin.prewarm_rows(message.rows)
		textures.clear()
		secondary_textures.clear()
		quickbar_id = int(message.quickbarId)
		rows = message.rows
		if not alloy_quickbar: update_compass_visibility()
		render(shown_page)
		if quickbar_hidden or not is_instance_valid(native_skin): admit_shortcuts()
		elif native_skin.admission_ready(): native_skin.try_admit()
		call_deferred("place")

func render(index: int) -> void:
	shown_page = index
	visible_banks = banks_for(index)
	if cells is GridContainer:
		cells.columns = 12 * visible_banks.size() if quickbar_side_by_side else 12
		if quickbar_spacing > 0.0:
			cells.remove_theme_constant_override("h_separation")
			cells.add_theme_constant_override("h_separation", cells.get_theme_constant("h_separation") + roundi(quickbar_spacing))
		else: cells.remove_theme_constant_override("h_separation")
	clear_slot_buttons()
	# The custom service may expose any of the 36 owners on a modifier
	# change. No button is visible or eligible until CX returns its bounds.
	var custom := custom_quickbar()
	var owners: Array = [0, 1, 2] if custom else visible_banks
	for bank: int in owners:
		for i in 12:
			var slot := bank * 12 + i
			var owner_view := quickbar_id
			if slot >= rows.size():
				continue
			var row: Dictionary = rows[slot]
			var button = AlloySlot.new() if alloy_quickbar else Slot.new()
			button.set_meta("quickbar_slot", slot)
			if alloy_quickbar:
				button.setup_input("" if custom else str(row.label))
				if custom: button.hide()
				button.native_hit = native_skin.alloy_control_hit.bind(owner_view, slot)
				for style in ["normal", "hover", "pressed", "hover_pressed", "disabled", "focus"]:
					button.add_theme_stylebox_override(style, StyleBoxEmpty.new())
			else:
				button.setup(str(row.label), row.uses, true)
				button.image.texture = textures.get(slot)
				button.secondary_image.texture = secondary_textures.get(slot)
			if not custom and not quickbar_lock_slots and not row.empty:
				button.payload = {"kind": "shortcut", "quickbarId": quickbar_id, "sourceIndex": slot}
			button.selected.connect(func():
				if quickbar_id == owner_view:
					activate(slot))
			button.activated.connect(func():
				if quickbar_id != owner_view:
					return
				selected_index = slot
				if not alloy_quickbar:
					caption.text = "Selected F%s · %s" % [slot % 12 + 1, str(row.label).left(30)]
					clear.disabled = false)
			button.context_requested.connect(func(point):
				if quickbar_id == owner_view: assignment_requested.emit(slot,point))
			button.accepts = func(data): return quickbar_id == owner_view and (data.get("kind") == "spell" and data.has("viewId") and data.has("entryId") or data.get("kind") == "record-entry" and record_valid.is_valid() and record_valid.call(data) or data.get("kind") == "native-inventory-item" and inventory_valid.is_valid() and inventory_valid.call(data) or data.get("kind") in ["radial-entry","item-radial-entry"] and radial_valid.is_valid() and radial_valid.call(data) or not custom and not quickbar_lock_slots and data.get("kind") == "shortcut" and int(data.get("quickbarId", -2)) == owner_view and data.has("sourceIndex"))
			button.dropped.connect(func(data):
				if quickbar_id != owner_view:
					return
				if data.kind == "spell":
					request.emit({"kind": "quickbar-assign", "viewId": data.viewId, "entryId": data.entryId, "index": slot})
				elif data.kind == "record-entry":
					request.emit({"kind": "sheet-assign", "viewId": data.viewId, "entryId": data.entryId, "index": slot})
				elif data.kind == "native-inventory-item":
					request.emit({"kind": "inventory-shortcut", "quickbarId": owner_view, "viewId": data.viewId, "entryId": data.entryId, "index": slot})
				elif data.kind in ["radial-entry","item-radial-entry"]:
					request.emit({"kind":"item-radial-shortcut" if data.kind=="item-radial-entry" else "radial-shortcut","quickbarId":owner_view,"requestId":data.requestId,"menuId":data.menuId,"slot":data.slot,"index":slot,"kindSource":data.kind})
				else:
					request.emit({"kind": "quickbar-move", "quickbarId": quickbar_id, "sourceIndex": data.sourceIndex, "index": slot}))
			if not alloy_quickbar:
				button.modulate = Color(1, 1, 1, 1.0 if row.enabled or row.empty else 0.5)
				var key := Label.new()
				key.text = "F%s" % (i + 1)
				key.visible = quickbar_labels_always or not row.empty
				key.position = Vector2(23, 41)
				key.add_theme_font_size_override("font_size", 10)
				key.mouse_filter = Control.MOUSE_FILTER_IGNORE
				button.add_child(key)
			cells.add_child(button)
			buttons[slot] = button
	for i in pages.size():
		pages[i].disabled = i == index
	if not alloy_quickbar: clear.disabled = selected_index < 0
	rendered.emit()

func activate(index: int) -> void:
	if quickbar_id >= 0 and index>=0 and index < rows.size() and rows[index].enabled:
		request.emit({"kind": "quickbar-activate", "quickbarId": quickbar_id, "index": index})

func _input(event: InputEvent) -> void:
	if alloy_quickbar and get_window().mode == Window.MODE_MINIMIZED: return
	if event is InputEventKey and event.pressed and suppress_chords.is_valid() and suppress_chords.call():
		return
	if custom_quickbar():
		if quickbar_id >= 0 and is_instance_valid(native_skin) and native_skin.cx_bar != null:
			native_skin.cx_bar.input_event(event)
		return
	if hover_bind_active and event is InputEventMouseButton and event.pressed and event.button_index in [MOUSE_BUTTON_LEFT, MOUSE_BUTTON_RIGHT]:
		if get_viewport().gui_get_hovered_control() != hover_bind_button: cancel_hover_binding()
	if not event is InputEventKey:
		return
	if quickbar_id < 0 or event.echo:
		return
	var focus := get_viewport().gui_get_focus_owner()
	var text_focus: bool = focus is LineEdit or focus is TextEdit or (is_instance_valid(focus) and focus.get_meta(&"alloy_edit", false))
	if hover_bind_active:
		if text_focus or not is_instance_valid(key_bindings) or not is_visible_in_tree() or key_bindings.capturing or not key_bindings.pending.is_empty():
			cancel_hover_binding()
		elif event.pressed:
			handle_hover_binding(event)
			get_viewport().set_input_as_handled()
		return
	var blocked: bool = text_focus or (is_instance_valid(key_bindings) and key_bindings.blocked())
	var bank_modifier := Bindings.physical(event) in [KEY_SHIFT, KEY_CTRL]
	# Follow modifier releases even while chat, a modal, or artwork hides the bar.
	if bank_modifier and (not event.pressed or not blocked):
		set_shown_page(Bindings.hotbar_page(event, page))
	# Rebinding the same view’s retained icons may briefly hide the panel.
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
		cancel_hover_binding()
		if is_instance_valid(native_skin) and native_skin.cx_bar != null: native_skin.cx_bar.lost_focus()
		if is_instance_valid(cells) and quickbar_id >= 0: set_shown_page(page)

func _exit_tree() -> void:
	cancel_hover_binding()
	if is_instance_valid(compass): compass.queue_free()
