extends PanelContainer

const ActionButton=preload("res://systems/radial_button.gd")
const Numbers=preload("res://systems/native_data/game_numbers.gd")
const Preferences = preload("res://systems/native_data/context_drawer_preferences.gd")
const ROW_HEIGHT:=32.0
var menu
var anchor:=Vector2.ZERO
var heading: Label
var back_button: Button
var description: Label
var scroll: ScrollContainer
var column: VBoxContainer
var buttons: Dictionary={}
var labels: Dictionary={}
var details: Dictionary={}
var icons: Dictionary={}
var preferences := Preferences.new()
var profile_scope := ""
var layout: Dictionary = Preferences.blank()
var live_entries: Array = []
var live_keys: Dictionary = {}
var menu_title := ""
var live_depth := 0
var folder := ""
var editing := false
var selected_slot := -1
var edit_button: Button
var editor: VBoxContainer
var editor_status: Label
var pin_button: Button
var hide_button: Button
var up_button: Button
var down_button: Button
var folder_name: LineEdit
var folder_controls: HBoxContainer
var folder_picker: ItemList
var delete_button: Button
var editor_folders: Array[String] = []
var folder_buttons: Dictionary = {}
var hover_timer: Timer
var hover_target: Button
var hover_action: Callable
var hover_scope := Vector2i(-1, -1)
var hover_origin := Vector2.ZERO
var row_revision := 0

func setup(owner) -> void:
	menu=owner
	var surface:=StyleBoxFlat.new()
	surface.bg_color=Color(0.055,0.047,0.038,0.98)
	surface.border_color=Color(0.66,0.54,0.33)
	surface.set_border_width_all(1)
	for side in [SIDE_LEFT,SIDE_TOP,SIDE_RIGHT,SIDE_BOTTOM]: surface.set_content_margin(side,8)
	add_theme_stylebox_override("panel",surface)

	var stack:=VBoxContainer.new()
	add_child(stack)
	var header:=HBoxContainer.new()
	stack.add_child(header)
	heading=Label.new()
	heading.text_overrun_behavior=TextServer.OVERRUN_TRIM_ELLIPSIS
	heading.size_flags_horizontal=Control.SIZE_EXPAND_FILL
	heading.add_theme_color_override("font_color",Color(1.0,0.9,0.71))
	header.add_child(heading)
	back_button=Button.new()
	back_button.focus_mode=Control.FOCUS_NONE
	back_button.pressed.connect(menu.back)
	header.add_child(back_button)

	description=Label.new()
	description.autowrap_mode=TextServer.AUTOWRAP_WORD_SMART
	stack.add_child(description)
	scroll=ScrollContainer.new()
	scroll.horizontal_scroll_mode=ScrollContainer.SCROLL_MODE_DISABLED
	stack.add_child(scroll)
	column=VBoxContainer.new()
	column.add_theme_constant_override("separation",2)
	column.size_flags_horizontal=Control.SIZE_EXPAND_FILL
	scroll.add_child(column)

func setup_editor() -> void:
	if is_instance_valid(editor): return
	edit_button = editor_button(back_button.get_parent(), "Edit layout", toggle_editor)
	back_button.get_parent().move_child(edit_button, back_button.get_index())
	editor = VBoxContainer.new()
	editor.hide()
	scroll.get_parent().add_child(editor)
	editor_status = Label.new()
	editor_status.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	editor.add_child(editor_status)
	var actions := HBoxContainer.new()
	editor.add_child(actions)
	pin_button = editor_button(actions, "Pin", toggle_rule.bind("pinned"))
	up_button = editor_button(actions, "Up", move_selected.bind(-1))
	down_button = editor_button(actions, "Down", move_selected.bind(1))
	hide_button = editor_button(actions, "Hide", toggle_rule.bind("hidden"))
	editor_button(actions, "Reset layout", save_layout.bind(Preferences.blank()))

	# Keep folder selection inside the drawer's input bounds and focus lifetime.
	folder_controls = HBoxContainer.new()
	editor.add_child(folder_controls)
	folder_picker = ItemList.new()
	folder_picker.custom_minimum_size.y = 64
	folder_picker.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	folder_picker.tooltip_text = "Select a folder for the action."
	folder_picker.item_selected.connect(assign_folder)
	folder_controls.add_child(folder_picker)
	delete_button = editor_button(folder_controls, "Delete folder", delete_folder)
	delete_button.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	var creation := HBoxContainer.new()
	editor.add_child(creation)
	folder_name = LineEdit.new()
	folder_name.placeholder_text = "Folder name"
	folder_name.max_length = 48
	folder_name.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	folder_name.text_submitted.connect(func(_name): add_folder())
	creation.add_child(folder_name)
	editor_button(creation, "Add folder", add_folder)

func editor_button(parent: Node, caption: String, action: Callable) -> Button:
	var button := Button.new()
	button.text = caption
	button.focus_mode = Control.FOCUS_NONE
	button.pressed.connect(action)
	parent.add_child(button)
	return button

func setup_hover() -> void:
	if is_instance_valid(hover_timer): return
	hover_timer = Timer.new()
	hover_timer.one_shot = true
	hover_timer.timeout.connect(open_hovered)
	add_child(hover_timer)

func schedule_hover(button: Button, action: Callable) -> void:
	if profile_scope.is_empty() or not menu.drawer_hover_expand or editing or menu.pending or button.disabled or not button.visible:
		return
	# When an in-place submenu places a fresh row under a stationary cursor,
	# wait for a new hover gesture instead of opening a second branch.
	if get_viewport().gui_is_dragging() or hover_target == button or get_viewport().get_mouse_position().is_equal_approx(hover_origin):
		return
	setup_hover()
	hover_target = button
	hover_action = action
	hover_scope = Vector2i(menu.request_id, menu.menu_id)
	hover_timer.start(maxf(0.12, float(menu.submenu_delay_usec) / 1000000.0))

func cancel_hover(button: Button = null) -> void:
	if button != null and button != hover_target: return
	if is_instance_valid(hover_timer): hover_timer.stop()
	hover_target = null
	hover_action = Callable()
	hover_scope = Vector2i(-1, -1)

func open_hovered() -> void:
	var action := hover_action
	var allowed: bool = visible and is_instance_valid(hover_target) and hover_target.is_hovered() and not hover_target.disabled
	allowed = allowed and menu.active and not menu.pending and menu.modal_admitted() and hover_scope == Vector2i(menu.request_id, menu.menu_id)
	cancel_hover()
	if allowed and action.is_valid(): action.call()

func add_row(slot: int) -> ActionButton:
	var button:=ActionButton.new()
	button.radial=menu
	button.circular=false
	button.custom_minimum_size.y=ROW_HEIGHT
	button.focus_mode=Control.FOCUS_NONE
	var action := press_action.bind(slot)
	button.button_down.connect(func(): button.set_meta("drawer_press_revision", row_revision))
	button.pressed.connect(func():
		if profile_scope.is_empty() or int(button.get_meta("drawer_press_revision", -1)) == row_revision: action.call())
	button.mouse_exited.connect(cancel_hover.bind(button))
	button.mouse_entered.connect(func():
		if bool(button.get_meta("submenu", false)): schedule_hover(button, action))
	column.add_child(button)
	buttons[slot]=button
	var row:=HBoxContainer.new()
	row.mouse_filter=Control.MOUSE_FILTER_IGNORE
	button.add_child(row)
	row.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	row.offset_left=6
	row.offset_right=-6
	row.add_theme_constant_override("separation",8)
	var icon:=TextureRect.new()
	icon.mouse_filter=Control.MOUSE_FILTER_IGNORE
	icon.expand_mode=TextureRect.EXPAND_IGNORE_SIZE
	icon.stretch_mode=TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	icon.custom_minimum_size=Vector2(23,23)
	row.add_child(icon)
	icons[slot]=icon
	var label:=Label.new()
	label.mouse_filter=Control.MOUSE_FILTER_IGNORE
	label.text_overrun_behavior=TextServer.OVERRUN_TRIM_ELLIPSIS
	label.size_flags_horizontal=Control.SIZE_EXPAND_FILL
	row.add_child(label)
	labels[slot]=label
	var detail:=Label.new()
	detail.mouse_filter=Control.MOUSE_FILTER_IGNORE
	row.add_child(detail)
	details[slot]=detail
	return button

func clear_live_actions() -> void:
	cancel_hover()
	editing = false
	folder = ""
	selected_slot = -1
	profile_scope = ""
	live_entries.clear()
	live_keys.clear()
	if is_instance_valid(edit_button): edit_button.hide()
	if is_instance_valid(editor):
		editor.hide()
		folder_name.clear()
		editor_folders.clear()
	for button in folder_buttons.values():
		column.remove_child(button)
		button.queue_free()
	folder_buttons.clear()

func show_message(text: String) -> void:
	clear_live_actions()
	heading.text="Actions"
	back_button.text="Close"
	description.text=text
	description.show()
	scroll.hide()
	reposition(0)
	show()

func show_actions(title: String, depth: int, entries: Array, scope: String = "") -> void:
	clear_live_actions()
	menu_title = title if not title.is_empty() else "Actions"
	live_depth = depth
	live_entries = entries.duplicate()
	# The menu can bind an icon before its folder is opened.
	for entry in live_entries:
		var slot := int(entry.slot)
		if not buttons.has(slot): add_row(slot)
	profile_scope = scope
	layout = preferences.read(scope)
	if not profile_scope.is_empty():
		setup_editor()
		edit_button.show()
		live_keys = Preferences.live_keys(entries)
	refresh_rows()
	scroll.scroll_vertical = 0
	show()

func entry_for(slot: int) -> Dictionary:
	for entry in live_entries:
		if int(entry.slot) == slot: return entry
	return {}

func rule_for(slot: int) -> Dictionary:
	return layout.rules.get(live_keys.get(slot, ""), {})

func displayed() -> Array[Dictionary]:
	var rows: Array[Dictionary] = []
	# The source index breaks ties so untouched rows retain their live order.
	for index in live_entries.size():
		var entry: Dictionary = live_entries[index]
		var rule := rule_for(int(entry.slot))
		if not editing and (rule.get("hidden", false) or rule.get("folder", "") != folder): continue
		var rank: int = layout.order.find(live_keys.get(int(entry.slot), ""))
		rows.append({"entry": entry, "rule": rule, "rank": (rank if rank >= 0 else Preferences.MAX_RULES + index) - (Preferences.MAX_RULES + live_entries.size() if rule.get("pinned", false) else 0)})
	rows.sort_custom(func(a, b): return a.rank < b.rank)
	return rows

func refresh_rows() -> void:
	row_revision += 1
	cancel_hover()
	hover_origin = get_viewport().get_mouse_position()
	heading.text = str(layout.folders[folder]) if layout.folders.has(folder) and not editing else menu_title
	back_button.text = "‹ Back" if live_depth > 0 or not folder.is_empty() or editing else "Close"
	if is_instance_valid(edit_button): edit_button.text = "Done" if editing else "Edit layout"
	for button in buttons.values(): button.hide()
	for button in folder_buttons.values(): button.hide()
	var shown := 0
	var rows := displayed()
	for row in rows:
		if row.rule.get("pinned", false):
			show_row(row.entry, row.rule)
			shown += 1
	if not editing and folder.is_empty():
		for id in layout.folders:
			if live_entries.any(func(entry):
				var rule := rule_for(int(entry.slot))
				return rule.get("folder", "") == id and not rule.get("hidden", false)):
				show_folder(id)
				shown += 1
	for row in rows:
		if not row.rule.get("pinned", false):
			show_row(row.entry, row.rule)
			shown += 1
	description.text = "No actions available"
	description.visible = shown == 0
	scroll.visible = shown > 0
	update_editor()
	reposition(shown)

func show_row(entry: Dictionary, rule: Dictionary) -> void:
	var slot := int(entry.slot)
	var button: ActionButton = buttons[slot] if buttons.has(slot) else add_row(slot)
	var submenu: bool = entry.get("submenu", false)
	var disabled: bool = entry.get("disabled", false)
	button.set_meta("submenu", submenu)
	button.disabled = not live_keys.has(slot) if editing else disabled
	button.tooltip_text = str(entry.label)
	button.payload = {}
	if entry.get("canDrag", false) and not disabled and not submenu and not editing:
		button.payload = {"kind": menu.shortcut_kind, "requestId": menu.request_id, "menuId": menu.menu_id, "slot": slot}
		button.tooltip_text += " · Drag to a shortcut"
	labels[slot].text = ("• " if editing and selected_slot == slot else "") + str(entry.label)
	var detail := "›" if submenu else Numbers.text(entry.get("uses"), "")
	if editing and rule.get("hidden", false): detail = "Hidden"
	elif editing and layout.folders.has(rule.get("folder", "")): detail = str(layout.folders[rule.folder])
	elif rule.get("pinned", false): detail = "★ " + detail
	details[slot].text = detail
	icons[slot].visible = not menu.hide_icons
	column.move_child(button, -1)
	button.modulate.a = 0.5 if disabled or (editing and rule.get("hidden", false)) else 1.0
	button.show()

func show_folder(id: String) -> void:
	var button: Button = folder_buttons.get(id)
	if not is_instance_valid(button):
		button = editor_button(column, "", enter_folder.bind(id))
		button.alignment = HORIZONTAL_ALIGNMENT_LEFT
		button.custom_minimum_size.y = ROW_HEIGHT
		button.mouse_exited.connect(cancel_hover.bind(button))
		button.mouse_entered.connect(schedule_hover.bind(button, enter_folder.bind(id)))
		folder_buttons[id] = button
	button.text = str(layout.folders[id]) + "  ›"
	column.move_child(button, -1)
	button.show()

func press_action(slot: int) -> void:
	if editing:
		if live_keys.has(slot):
			selected_slot = slot
			refresh_rows()
		return
	menu.choose(slot)

func can_choose(slot: int) -> bool:
	# Opening the live menu establishes action ownership. A layout can change
	# only which of those exact rows the drawer currently presents.
	return not editing and menu.visible and buttons.has(slot) and buttons[slot].is_visible_in_tree() and not buttons[slot].disabled

func enter_folder(id: String) -> void:
	if editing or not layout.folders.has(id): return
	folder = id
	refresh_rows()
	scroll.scroll_vertical = 0

func back_local() -> bool:
	if editing:
		toggle_editor()
	elif not folder.is_empty():
		folder = ""
		refresh_rows()
	else:
		return false
	return true

func toggle_editor() -> void:
	if profile_scope.is_empty(): return
	editing = not editing
	folder = ""
	selected_slot = -1
	folder_name.clear()
	folder_picker.deselect_all()
	refresh_rows()
	scroll.scroll_vertical = 0

func update_editor() -> void:
	if not is_instance_valid(editor): return
	editor.visible = editing
	if not editing: return
	var entry := entry_for(selected_slot)
	var has_item := not entry.is_empty()
	var rule := rule_for(selected_slot)
	editor_status.text = preferences.failure if not preferences.failure.is_empty() else str(entry.get("label", "Select an action to customize."))
	pin_button.text = "Unpin" if rule.get("pinned", false) else "Pin"
	hide_button.text = "Show" if rule.get("hidden", false) else "Hide"
	for button in [pin_button, hide_button, up_button, down_button]: button.disabled = not has_item
	var folder_id := str(rule.get("folder", "")) if has_item else selected_editor_folder()
	var choices: Array[String] = [""]
	for id in layout.folders: choices.append(id)
	folder_controls.visible = choices.size() > 1
	if choices != editor_folders:
		editor_folders = choices
		folder_picker.clear()
		for id in editor_folders: folder_picker.add_item(str(layout.folders.get(id, "No folder")))
	var index := maxi(0, editor_folders.find(folder_id))
	if not folder_picker.is_selected(index): folder_picker.select(index)
	delete_button.disabled = index == 0

func selected_editor_folder() -> String:
	var selection := folder_picker.get_selected_items()
	if selection.is_empty() or selection[0] >= editor_folders.size(): return ""
	return editor_folders[selection[0]]

func save_layout(value: Dictionary) -> void:
	if preferences.write(profile_scope, value):
		layout = Preferences.normalized(value)
	refresh_rows()

func edit_rule(field: String, value: Variant) -> void:
	var key: String = live_keys.get(selected_slot, "")
	if key.is_empty(): return
	var next := layout.duplicate(true)
	var rule: Dictionary = next.rules.get(key, {})
	rule[field] = value
	next.rules[key] = rule
	save_layout(next)

func toggle_rule(field: String) -> void:
	edit_rule(field, not bool(rule_for(selected_slot).get(field, false)))

func move_selected(direction: int) -> void:
	var key: String = live_keys.get(selected_slot, "")
	if key.is_empty(): return
	var corresponding := rule_for(selected_slot)
	var siblings: Array[String] = []
	for row in displayed():
		if row.rule.get("folder", "") != corresponding.get("folder", "") or row.rule.get("pinned", false) != corresponding.get("pinned", false): continue
		var sibling: String = live_keys.get(int(row.entry.slot), "")
		if not sibling.is_empty(): siblings.append(sibling)
	var first := siblings.find(key)
	var second := first + direction
	if first < 0 or second < 0 or second >= siblings.size(): return
	var next := layout.duplicate(true)
	# Each sibling has a key; absent rows retain their saved order too.
	for sibling in siblings:
		if not next.order.has(sibling): next.order.append(sibling)
	var old_index: int = next.order.find(key)
	var new_index: int = next.order.find(siblings[second])
	next.order[old_index] = next.order[new_index]
	next.order[new_index] = key
	save_layout(next)

func assign_folder(index: int) -> void:
	if not editing or index < 0 or index >= editor_folders.size(): return
	delete_button.disabled = index == 0
	if live_keys.has(selected_slot) and rule_for(selected_slot).get("folder", "") != editor_folders[index]:
		edit_rule("folder", editor_folders[index])

func add_folder() -> void:
	var value := folder_name.text.strip_edges()
	var id := value.to_lower()
	if value.is_empty() or layout.folders.has(id) or layout.folders.size() >= Preferences.MAX_FOLDERS: return
	var next := layout.duplicate(true)
	next.folders[id] = value
	var key: String = live_keys.get(selected_slot, "")
	if not key.is_empty():
		var rule: Dictionary = next.rules.get(key, {})
		rule.folder = id
		next.rules[key] = rule
	save_layout(next)
	if preferences.failure.is_empty(): folder_name.clear()

func delete_folder() -> void:
	var id := selected_editor_folder()
	if not editing or id.is_empty(): return
	var next := layout.duplicate(true)
	next.folders.erase(id)
	for rule in next.rules.values():
		if rule.get("folder", "") == id: rule.folder = ""
	save_layout(next)

func reposition(row_count: int) -> void:
	var inverse:=get_canvas_transform().affine_inverse()
	var bounds:=inverse*get_viewport_rect()
	var width:=maxf(0,minf(310,bounds.size.x-24))
	var reserved := 78.0 + (editor.get_combined_minimum_size().y if editing else 0.0)
	scroll.custom_minimum_size=Vector2(width,maxf(0,minf(row_count*(ROW_HEIGHT+2),bounds.size.y-reserved)))
	description.custom_minimum_size.x=width
	custom_minimum_size.x=width+16
	size=get_combined_minimum_size()
	var margin:=Vector2(4,4)
	position=(inverse*anchor+Vector2(6,6)).clamp(bounds.position+margin,(bounds.end-size-margin).max(bounds.position+margin))

func blocks_pointer(point: Vector2) -> bool:
	return visible and Rect2(Vector2.ZERO,size).has_point(get_global_transform_with_canvas().affine_inverse()*point)
