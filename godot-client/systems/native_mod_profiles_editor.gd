extends VBoxContainer

signal request(value: Dictionary)

const ProfileEditor = preload("res://systems/native_data/mod_profile_editor.gd")

var model := ProfileEditor.new()
var picker := OptionButton.new()
var available := ItemList.new()
var ordered := ItemList.new()
var details := TextEdit.new()
var status := Label.new()
var profile_name := LineEdit.new()
var editor_buttons: Array[Button] = []

func setup() -> void:
	model.request.connect(request.emit)
	model.changed.connect(_sync)
	add_child(picker)
	picker.tooltip_text = "Select the profile for the next connection. Restart the client to update the main menu."
	picker.item_selected.connect(_select.bind("@profile"))
	var profile_controls := HBoxContainer.new()
	add_child(profile_controls)
	profile_name.placeholder_text = "Profile name"
	profile_name.max_length = ProfileEditor.NAME_LIMIT
	profile_name.text_changed.connect(_edit_name)
	profile_name.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	profile_controls.add_child(profile_name)
	_button(profile_controls, "New", "@new")
	_button(profile_controls, "Rename", "@rename")
	var source_row := HBoxContainer.new()
	add_child(source_row)
	_source_column(source_row, "Available sources", available)
	_source_column(source_row, "Enabled, first priority at top", ordered)
	available.item_selected.connect(_select.bind("@available"))
	ordered.item_selected.connect(_select.bind("@ordered"))
	var actions := HBoxContainer.new()
	add_child(actions)
	_button(actions, "Enable", "@enable")
	_button(actions, "Disable", "@disable")
	_button(actions, "Raise priority", "@raise")
	_button(actions, "Lower priority", "@lower")
	var footer := HBoxContainer.new()
	add_child(footer)
	_button(footer, "Save and check conflicts", "@modSave")
	_button(footer, "Use Original order", "@original")
	status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	add_child(status)
	details.editable = false
	details.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	details.custom_minimum_size = Vector2(490, 125)
	add_child(details)

func _source_column(parent: Container, caption: String, list: ItemList) -> void:
	var column := VBoxContainer.new()
	column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	parent.add_child(column)
	var title := Label.new()
	title.text = caption
	column.add_child(title)
	list.custom_minimum_size = Vector2(225, 146)
	column.add_child(list)

func _button(parent: Control, caption: String, id: String) -> void:
	var button := Button.new()
	button.text = caption
	button.pressed.connect(_act.bind(id))
	parent.add_child(button)
	editor_buttons.append(button)

func request_profiles() -> void:
	model.request_profiles()

func receive(message: Dictionary) -> void:
	model.receive(message)

func _select(index: int, id: String) -> void:
	model.action(id, {"index": index, "revision": model.revision})

func _edit_name(value: String) -> void:
	model.action("@name", value)

func _act(id: String) -> void:
	model.action(id, model.revision)

func _sync() -> void:
	var state := model.data()
	picker.disabled = state.busy
	profile_name.editable = not state.busy
	for button in editor_buttons: button.disabled = state.busy
	if profile_name.text != state.name: profile_name.text = state.name
	status.text = state.status
	if details.text != state.details: details.text = state.details
	if picker.item_count != state.profiles.size():
		picker.clear()
		for title: String in state.profiles: picker.add_item(title)
	else:
		for index in picker.item_count:
			if picker.get_item_text(index) != state.profiles[index]:
				picker.set_item_text(index, state.profiles[index])
	picker.select(state.profile)
	_sync_list(available, state.available, model.available_ids, state.left)
	_sync_list(ordered, state.ordered, model.ordered_ids, state.right)

func _sync_list(list: ItemList, names: Array, ids: Array, selected: int) -> void:
	# Keep the native scroll position while typing or inspecting a source.
	var rebuild := list.item_count != names.size()
	if not rebuild:
		for index in list.item_count:
			if list.get_item_metadata(index) != ids[index] or list.get_item_text(index) != names[index]:
				rebuild = true
				break
	if rebuild:
		list.clear()
		for index in names.size():
			list.add_item(names[index])
			list.set_item_metadata(index, ids[index])
	if selected < 0:
		list.deselect_all()
	elif not list.is_selected(selected):
		list.select(selected)
		list.ensure_current_is_visible()

func _unhandled_key_input(event: InputEvent) -> void:
	if is_visible_in_tree() and event is InputEventKey and event.pressed and event.keycode == KEY_ESCAPE:
		hide()
		get_viewport().set_input_as_handled()
