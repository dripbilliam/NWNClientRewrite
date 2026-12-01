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
const Images = preload("res://systems/runtime_image.gd")
const Bindings = preload("res://systems/native_key_bindings.gd")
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
func extra_art_ready() -> bool:
	return not admission_check.is_valid() or bool(admission_check.call())
func set_key_bindings(value) -> void:
	if is_instance_valid(key_bindings) and key_bindings.changed.is_connected(binding_changed): key_bindings.changed.disconnect(binding_changed)
	key_bindings=value
	if is_instance_valid(key_bindings): key_bindings.changed.connect(binding_changed)
func binding_changed() -> void:
	if visible and is_instance_valid(cells): render(shown_page)

func set_quickbar_layout(banks: int, side_by_side: bool, scale_value: float, lock_slots: bool, lock_position: bool, placement: Vector2, positions: Dictionary = {}, labels_always: bool = true) -> void:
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
	if layout_changed:
		if quickbar_id >= 0 and is_instance_valid(cells): render(shown_page)
		else: visible_banks = banks_for(shown_page)
	else:
		if labels_changed and quickbar_id >= 0 and is_instance_valid(cells):
			if is_instance_valid(native_skin) and native_skin.layout_ready: native_skin.refresh_key_labels()
			else: render(shown_page)
		if placement_changed and is_instance_valid(cells): place()

func banks_for(index: int) -> Array[int]:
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
	if index == shown_page: return
	if banks_for(index) == visible_banks:
		shown_page = index
		for i in pages.size(): pages[i].disabled = i == index
	else:
		render(index)

func setup() -> void:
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
	get_viewport().size_changed.connect(place)
	visibility_changed.connect(func():
		if quickbar_id >= 0 and is_visible_in_tree(): shortcut_input_admitted = true)
	reset()

func reset() -> void:
	quickbar_id = -1
	shortcut_input_admitted = false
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
	if is_instance_valid(native_skin) and native_skin.layout_ready: return native_skin.blocks_pointer(point)
	return get_global_rect().has_point(point)

func place() -> void:
	if is_instance_valid(native_skin) and native_skin.layout_ready:
		native_skin.place(); return
	position = Vector2(maxf(0, (get_viewport_rect().size.x - size.x) / 2), maxf(0, get_viewport_rect().size.y - size.y - 8))

func receive(message: Dictionary) -> void:
	if message.kind == "quickbar-icon":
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
		if is_instance_valid(native_skin):
			hide()
			native_skin.prewarm_rows(message.rows)
		textures.clear()
		secondary_textures.clear()
		quickbar_id = int(message.quickbarId)
		rows = message.rows
		render(shown_page)
		if not is_instance_valid(native_skin):
			show()
			shortcut_input_admitted = is_visible_in_tree()
		elif native_skin.admission_ready(): native_skin.try_admit()
		call_deferred("place")

func render(index: int) -> void:
	shown_page = index
	visible_banks = banks_for(index)
	if cells is GridContainer:
		cells.columns = 12 * visible_banks.size() if quickbar_side_by_side else 12
	clear_slot_buttons()
	for bank in visible_banks:
		for i in 12:
			var slot := bank * 12 + i
			var owner_view := quickbar_id
			if slot >= rows.size():
				continue
			var row: Dictionary = rows[slot]
			var button := Slot.new()
			button.setup(str(row.label), row.uses, true)
			button.image.texture = textures.get(slot)
			button.secondary_image.texture = secondary_textures.get(slot)
			if not quickbar_lock_slots and not row.empty:
				button.payload = {"kind": "shortcut", "quickbarId": quickbar_id, "sourceIndex": slot}
			button.selected.connect(func():
				if quickbar_id == owner_view:
					activate(slot))
			button.activated.connect(func():
				if quickbar_id != owner_view:
					return
				selected_index = slot
				caption.text = "Selected F%s · %s" % [slot % 12 + 1, str(row.label).left(30)]
				clear.disabled = false)
			button.context_requested.connect(func(point):
				if quickbar_id == owner_view: assignment_requested.emit(slot,point))
			button.accepts = func(data): return quickbar_id == owner_view and (data.get("kind") == "spell" and data.has("viewId") and data.has("entryId") or data.get("kind") == "record-entry" and record_valid.is_valid() and record_valid.call(data) or data.get("kind") == "native-inventory-item" and inventory_valid.is_valid() and inventory_valid.call(data) or data.get("kind") in ["radial-entry","item-radial-entry"] and radial_valid.is_valid() and radial_valid.call(data) or not quickbar_lock_slots and data.get("kind") == "shortcut" and int(data.get("quickbarId", -2)) == owner_view and data.has("sourceIndex"))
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
	for i in 3:
		pages[i].disabled = i == index
	clear.disabled = selected_index < 0
	rendered.emit()

func activate(index: int) -> void:
	if quickbar_id >= 0 and index>=0 and index < rows.size() and rows[index].enabled:
		request.emit({"kind": "quickbar-activate", "quickbarId": quickbar_id, "index": index})

func _input(event: InputEvent) -> void:
	if not event is InputEventKey:
		return
	if quickbar_id < 0 or event.echo:
		return
	var focus := get_viewport().gui_get_focus_owner()
	var blocked: bool = focus is LineEdit or focus is TextEdit or (is_instance_valid(key_bindings) and key_bindings.blocked())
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
		if index>=0: activate(index); get_viewport().set_input_as_handled(); return
		if key_bindings.action_matches(67,event): spellbook_requested.emit(); get_viewport().set_input_as_handled()
		return
	if event.keycode == KEY_B:
		spellbook_requested.emit()
		get_viewport().set_input_as_handled()
	elif event.keycode >= KEY_F1 and event.keycode <= KEY_F12:
		var index := Bindings.hotbar_page(event, page) * 12 + int(event.keycode - KEY_F1)
		activate(index)
		get_viewport().set_input_as_handled()

func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_WINDOW_FOCUS_OUT and is_instance_valid(cells) and quickbar_id >= 0:
		set_shown_page(page)
