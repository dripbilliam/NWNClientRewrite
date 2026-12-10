extends VBoxContainer

signal request(value: Dictionary)

var picker := OptionButton.new()
var available := ItemList.new()
var ordered := ItemList.new()
var details := TextEdit.new()
var status := Label.new()
var profile_name := LineEdit.new()
var editor_buttons: Array[Button] = []
var profiles: Array = []
var sources: Array = []
var active := ""
var pending := 0
var serial := 0

func setup() -> void:
	add_child(picker)
	picker.tooltip_text = "Select the profile for the next connection. Restart the client to update the main menu."
	picker.item_selected.connect(_select_profile)
	var profile_controls := HBoxContainer.new()
	add_child(profile_controls)
	profile_name.placeholder_text = "Profile name"
	profile_name.max_length = 64
	profile_name.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	profile_controls.add_child(profile_name)
	_button(profile_controls, "New", _new_profile)
	_button(profile_controls, "Rename", _rename_profile)
	var source_row := HBoxContainer.new()
	add_child(source_row)
	_source_column(source_row, "Available sources", available)
	_source_column(source_row, "Enabled, first priority at top", ordered)
	available.item_selected.connect(_describe_source.bind(available))
	ordered.item_selected.connect(_describe_source.bind(ordered))
	var actions := HBoxContainer.new()
	add_child(actions)
	_button(actions, "Enable", _enable)
	_button(actions, "Disable", _disable)
	_button(actions, "Raise priority", _move.bind(-1))
	_button(actions, "Lower priority", _move.bind(1))
	var footer := HBoxContainer.new()
	add_child(footer)
	_button(footer, "Save and check conflicts", _save)
	_button(footer, "Use Original order", _use_original)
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

func _button(parent: Control, caption: String, callback: Callable) -> void:
	var button := Button.new()
	button.text = caption
	button.pressed.connect(callback)
	parent.add_child(button)
	editor_buttons.append(button)

func request_profiles() -> void:
	if pending == 0: _send("mod-profiles-list")

func _send(kind: String, value: Dictionary = {}) -> void:
	if pending != 0: return
	serial += 1
	pending = serial
	status.text = "Reading local mod profiles…"
	details.clear()
	_set_editor_busy(true)
	request.emit({"kind": kind, "requestId": pending, "value": value})

func receive(message: Dictionary) -> void:
	if int(message.get("requestId", 0)) != pending or pending <= 0: return
	pending = 0
	_set_editor_busy(false)
	var result: Variant = message.get("result")
	if not result is Dictionary:
		status.text = str(message.get("error", "Could not read local mod profiles."))
		return
	profiles = result.profiles
	sources = result.available
	active = str(result.active)
	_refresh_picker()
	var lines: PackedStringArray = []
	for issue: Dictionary in result.issues:
		lines.append(_source_name(str(issue.get("sourceId", ""))) + " · " + str(issue.message))
	for conflict: Dictionary in result.conflicts:
		var alternatives: PackedStringArray = []
		for candidate: Dictionary in conflict.candidates:
			alternatives.append(str(candidate.name))
		lines.append("%s (%d) · %s wins over %s" % [conflict.resRef, int(conflict.type), conflict.winner.name,
			", ".join(alternatives.slice(1))])
	details.text = "\n".join(lines)
	if active.is_empty():
		status.text = "Original resource order is selected."
	else:
		status.text = "%d local conflicts%s. Server-required content keeps its priority." % [
			int(result.conflictCount), " (partial list)" if result.conflictsTruncated else ""]

func _set_editor_busy(busy: bool) -> void:
	picker.disabled = busy
	profile_name.editable = not busy
	for button in editor_buttons: button.disabled = busy

func _show_unsaved_changes() -> void:
	details.clear()
	status.text = "Save and check conflicts to update the results for this profile."

func _refresh_picker() -> void:
	picker.clear()
	picker.add_item("Original")
	var chosen := 0
	for profile: Dictionary in profiles:
		picker.add_item(profile.name)
		if profile.id == active: chosen = picker.item_count - 1
	picker.select(chosen)
	_refresh_sources()

func _select_profile(index: int) -> void:
	if pending != 0: return
	var selected := str(profiles[index - 1].id) if index > 0 else ""
	if selected == active: return
	active = selected
	_refresh_sources()
	_show_unsaved_changes()

func _profile() -> Dictionary:
	for profile: Dictionary in profiles:
		if profile.id == active: return profile
	return {}

func _source_name(id: String) -> String:
	for row: Dictionary in sources:
		if row.id == id: return str(row.name)
	return id

func _refresh_sources() -> void:
	ordered.clear()
	available.clear()
	var current: Dictionary = _profile()
	var order: Array = current.get("order", [])
	if current.is_empty():
		for row: Dictionary in sources:
			if row.enabledByDefault: order.append(row.id)
	for source: Dictionary in sources:
		if not source.id in order:
			_add_source(available, source.id)
	for id: String in order: _add_source(ordered, id)

func _add_source(list: ItemList, id: String) -> void:
	var index := list.add_item(_source_name(id))
	list.set_item_metadata(index, id)

func _describe_source(index: int, list: ItemList) -> void:
	var id: String = list.get_item_metadata(index)
	for source: Dictionary in sources:
		if source.id != id: continue
		var dependencies: PackedStringArray = []
		for required: String in source.requires:
			dependencies.append(_source_name(required))
		status.text = "%s · %s" % [source.kind, source.name]
		if not dependencies.is_empty(): status.text += " · Requires " + ", ".join(dependencies)
		return
	status.text = "This source is missing."

func _new_profile() -> void:
	var title := profile_name.text.strip_edges()
	if title.is_empty() or profiles.size() >= 32:
		status.text = "Enter a name and keep at most 32 profiles."
		return
	var order: Array = []
	for index in ordered.item_count: order.append(ordered.get_item_metadata(index))
	var id := "profile-" + Crypto.new().generate_random_bytes(10).hex_encode()
	profiles.append({"id": id, "name": title, "order": order})
	active = id
	profile_name.clear()
	_refresh_picker()
	_show_unsaved_changes()

func _rename_profile() -> void:
	var current := _profile()
	var title := profile_name.text.strip_edges()
	if current.is_empty() or title.is_empty(): return
	current.name = title
	profile_name.clear()
	_refresh_picker()
	_show_unsaved_changes()

func _enable() -> void:
	var current := _profile()
	var selected := available.get_selected_items()
	if current.is_empty() or selected.is_empty(): return
	current.order.append(available.get_item_metadata(selected[0]))
	_refresh_sources()
	_show_unsaved_changes()

func _disable() -> void:
	var current := _profile()
	var selected := ordered.get_selected_items()
	if current.is_empty() or selected.is_empty(): return
	current.order.remove_at(selected[0])
	_refresh_sources()
	_show_unsaved_changes()

func _move(direction: int) -> void:
	var current := _profile()
	var selected := ordered.get_selected_items()
	if current.is_empty() or selected.is_empty(): return
	var index := int(selected[0])
	var destination := index + direction
	if destination < 0 or destination >= current.order.size(): return
	var value: String = current.order.pop_at(index)
	current.order.insert(destination, value)
	_refresh_sources()
	ordered.select(destination)
	ordered.ensure_current_is_visible()
	_show_unsaved_changes()

func _use_original() -> void:
	active = ""
	_save()

func _save() -> void:
	_send("mod-profiles-save", {"active": active, "profiles": profiles})

func _unhandled_key_input(event: InputEvent) -> void:
	if is_visible_in_tree() and event is InputEventKey and event.pressed and event.keycode == KEY_ESCAPE:
		hide()
		get_viewport().set_input_as_handled()
