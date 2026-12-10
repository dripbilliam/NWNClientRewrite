extends "res://systems/draggable_panel.gd"

const Transfer = preload("res://systems/native_data/portable_preferences.gd")
const ModProfiles = preload("res://systems/native_mod_profiles_editor.gd")

var transfer_store := Transfer.new()
var settings
var tabs: TabContainer
var mods: ModProfiles
var mod_toggle: Button
var development_folder: FileDialog
var development_toggle: CheckBox
var development_status: Label
var transfer_target: OptionButton
var import_source := ""
var character := ""
var plan: Dictionary = {}
var rollback_armed := false
var status: Label
var preview: TextEdit
var apply_button: Button
var rollback_button: Button
var cancel_button: Button
var export_button: Button
var import_button: Button
var export_dialog: FileDialog
var import_dialog: FileDialog

func setup(render_path: String, layout_path: String, local_settings = null) -> void:
	transfer_store.configure(render_path, layout_path)
	settings = local_settings
	configure("Client Tools", "portable-preferences", Vector2(110, 80), layout_path)
	tabs = TabContainer.new()
	content.add_child(tabs)
	if is_instance_valid(settings): _setup_local_content(_tab("Local Content"))
	var transfer := _tab("Preference Transfer")
	var targets := HBoxContainer.new()
	transfer.add_child(targets)
	var target_label := Label.new()
	target_label.text = "Transfer scope"
	targets.add_child(target_label)
	transfer_target = OptionButton.new()
	transfer_target.fit_to_longest_item = false
	transfer_target.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	transfer_target.item_selected.connect(_change_target)
	targets.add_child(transfer_target)
	var files := HBoxContainer.new()
	transfer.add_child(files)
	export_button = _button(files, "Export preferences…", _choose_export)
	import_button = _button(files, "Preview import…", _choose_import)
	rollback_button = _button(files, "Preview rollback", _review_rollback)
	preview = TextEdit.new()
	preview.custom_minimum_size = Vector2(440, 228)
	preview.editable = false
	preview.placeholder_text = "Changes appear here before you schedule an import."
	preview.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	transfer.add_child(preview)
	var actions := HBoxContainer.new()
	transfer.add_child(actions)
	apply_button = _button(actions, "Apply next launch", _schedule)
	cancel_button = _button(actions, "Cancel queued change", _cancel_queue)
	status = Label.new()
	status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	transfer.add_child(status)
	export_dialog = _file_dialog(FileDialog.FILE_MODE_SAVE_FILE, "Export portable preferences", _export_file)
	import_dialog = _file_dialog(FileDialog.FILE_MODE_OPEN_FILE, "Open portable preferences", _review_file)
	visibility_changed.connect(func():
		if not visible: _close_dialogs())
	get_viewport().size_changed.connect(_fit)
	hide()
	_controls()

func _tab(caption: String) -> VBoxContainer:
	var scroll := ScrollContainer.new()
	scroll.name = caption
	tabs.add_child(scroll)
	var body := VBoxContainer.new()
	body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(body)
	return body

func _setup_local_content(local: VBoxContainer) -> void:
	development_toggle = CheckBox.new()
	development_toggle.text = "Reload changed development assets"
	development_toggle.tooltip_text = "Watch the selected folder and reload compatible changes during play. Some edits take effect after re-entering the area or when the effect next spawns. Server-required resources keep their priority."
	development_toggle.toggled.connect(settings.set_development_assets_enabled)
	local.add_child(development_toggle)
	_button(local, "Choose development asset folder…", _choose_development_folder)
	development_status = Label.new()
	development_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	local.add_child(development_status)
	settings.development_assets_status_changed.connect(_refresh_development)
	development_folder = FileDialog.new()
	development_folder.title = "Development asset folder"
	development_folder.access = FileDialog.ACCESS_FILESYSTEM
	development_folder.file_mode = FileDialog.FILE_MODE_OPEN_DIR
	development_folder.dir_selected.connect(settings.set_development_assets_folder)
	add_child(development_folder)
	mod_toggle = _button(local, "Manage mod profiles…", _toggle_mod_profiles)
	mods = ModProfiles.new()
	local.add_child(mods)
	mods.setup()
	mods.hide()

func _refresh_development(message: String) -> void:
	development_toggle.set_pressed_no_signal(settings.development_assets_enabled)
	development_status.text = message

func _choose_development_folder() -> void:
	if not settings.development_assets_folder.is_empty():
		development_folder.current_dir = settings.development_assets_folder
	development_folder.popup_centered_ratio(0.65)

func _toggle_mod_profiles() -> void:
	mods.visible = not mods.visible
	mod_toggle.text = "Hide mod profiles" if mods.visible else "Manage mod profiles…"
	if mods.visible: mods.request_profiles()

func _fit() -> void:
	var room := get_viewport_rect().size
	tabs.custom_minimum_size = Vector2(clampf(room.x - 75.0, 220.0, 605.0), clampf(room.y - 134.0, 130.0, 485.0))
	reset_size()
	_clamp()

func close_top() -> void:
	for dialog in [development_folder, import_dialog, export_dialog]:
		if is_instance_valid(dialog) and dialog.visible:
			dialog.hide()
			return
	hide()

func _close_dialogs() -> void:
	for dialog in [development_folder, import_dialog, export_dialog]:
		if is_instance_valid(dialog): dialog.hide()

func _button(parent: Control, caption: String, handler: Callable) -> Button:
	var button := Button.new()
	button.text = caption
	button.focus_mode = Control.FOCUS_NONE
	button.pressed.connect(handler)
	parent.add_child(button)
	return button

func _file_dialog(mode: int, caption: String, handler: Callable) -> FileDialog:
	var dialog := FileDialog.new()
	dialog.title = caption
	dialog.access = FileDialog.ACCESS_FILESYSTEM
	dialog.file_mode = mode
	dialog.filters = PackedStringArray(["*.json ; Portable preferences"])
	dialog.file_selected.connect(handler)
	add_child(dialog)
	return dialog

func open_tools() -> void:
	if is_instance_valid(settings):
		_refresh_development(settings.development_assets_status)
		if mods.visible: mods.request_profiles()
	refresh_targets()
	_reset_preview()
	show()
	move_to_front()
	_fit()

func refresh_targets() -> void:
	var previous := character
	transfer_target.clear()
	transfer_target.add_item("Settings and keybindings only")
	transfer_target.set_item_metadata(0, "")
	var selected := 0
	for row in transfer_store.hud.transfer_characters():
		var index := transfer_target.item_count
		transfer_target.add_item(str(row.label) + " · Include named HUD layouts")
		transfer_target.set_item_metadata(index, row.id)
		if row.id == previous: selected = index
	transfer_target.select(selected)
	character = str(transfer_target.get_item_metadata(selected))

func _change_target(index: int) -> void:
	character = str(transfer_target.get_item_metadata(index))
	if import_source.is_empty(): _reset_preview()
	else: _review_file(import_source)

func _reset_preview() -> void:
	import_source = ""
	plan = {}
	rollback_armed = false
	preview.clear()
	var recent := transfer_store.last_result()
	if transfer_store.pending(): status.text = "A preference change is queued for the next launch."
	elif not recent.is_empty(): status.text = str(recent.get("message",""))
	else: status.text = "Select a saved character to include named HUD layouts with your settings and keybindings."
	_controls()

func _controls() -> void:
	var available := transfer_store.available()
	var queued := transfer_store.pending()
	export_button.disabled = not available
	import_button.disabled = not available
	rollback_button.disabled = not available or not transfer_store.has_backup()
	apply_button.disabled = not available or queued or not plan.get("ok",false) or plan.get("changes",[]).is_empty()
	cancel_button.disabled = not queued

func _choose_export() -> void:
	export_dialog.current_file = "NWNAnalog-preferences.json"
	export_dialog.popup_centered_ratio(0.7)

func _choose_import() -> void:
	import_dialog.popup_centered_ratio(0.7)

func _export_file(path: String) -> void:
	if path.get_extension().to_lower() != "json":
		status.text = "Choose a JSON filename for the export."
		return
	var bundle := transfer_store.export_bundle(character)
	if not bundle.ok:
		status.text = str(bundle.message)
	elif transfer_store.store_text(path, bundle.text) != OK:
		status.text = "The preference export could not be written."
	else:
		status.text = "Exported portable preferences."

func _review_file(path: String) -> void:
	import_source = path
	_review(transfer_store.inspect_file(path, character, not character.is_empty()), false)

func _review_rollback() -> void:
	import_source = ""
	_review(transfer_store.inspect_rollback(), true)

func _display_value(value: Variant) -> String:
	return "Default" if value == null else JSON.stringify(value, "", true)

func _review(value: Dictionary, rollback: bool) -> void:
	plan = value
	rollback_armed = rollback
	preview.clear()
	if not value.get("ok", false):
		status.text = str(value.message)
	else:
		var sections := {"settings":"Settings", "layout":"Keybindings and window/chat layout", "hud_layouts":"Named HUD layouts"}
		var prior_group := ""
		var lines: Array[String] = []
		for change in value.changes:
			if change.group != prior_group:
				if not lines.is_empty(): lines.append("")
				lines.append(sections[change.group])
				prior_group = change.group
			if change.group == "hud_layouts":
				var action := "Remove" if change.after == null else ("Add" if change.before == null else "Replace")
				lines.append("%s %s" % [action, change.field])
			else:
				lines.append("%s   %s → %s" % [change.field, _display_value(change.before), _display_value(change.after)])
		preview.text = "\n".join(lines)
		status.text = "These values already match." if lines.is_empty() else "%d changes. Restart the client after scheduling to apply them." % value.changes.size()
	_controls()

func _schedule() -> void:
	if apply_button.disabled: return
	var saved := transfer_store.stage_rollback() if rollback_armed else transfer_store.stage_import(plan)
	status.text = ("Rollback queued for the next launch." if rollback_armed else "Import queued for the next launch.") if saved else "The change could not be queued."
	if saved:
		plan = {}
		import_source = ""
	_controls()

func _cancel_queue() -> void:
	status.text = "Cancelled the queued change." if transfer_store.cancel_pending() else "The queued change could not be cancelled."
	_controls()
