extends "res://systems/draggable_panel.gd"

const Model = preload("res://systems/native_data/hud_layout_profile.gd")
const PANEL_COMMANDS := {"inventory":"inventory", "character-sheet":"character", "spellbook":"spells",
	"area-map":"map", "journal":"journal", "players":"pvp"}
const INVALID := 2130706432

var model := Model.new()
var identity := ""
var owner_ui
var profiles: Dictionary = {}
var active := false
var names: OptionButton
var name_edit: LineEdit
var status: Label
var save_button: Button
var apply_button: Button
var delete_button: Button
var default_button: Button
var leave_button: Button
var map_level_baseline := -1
var visibility_baseline: Dictionary = {}
var _resize_connections: Dictionary = {}

func setup(path: String) -> void:
	model.configure(path)
	configure("HUD layout profiles", "hud-layout-profiles", Vector2(100, 80), path)
	name_edit = LineEdit.new()
	name_edit.placeholder_text = "Layout name"
	name_edit.max_length = 40
	name_edit.text_submitted.connect(func(_name: String): _save_named())
	content.add_child(name_edit)
	var chooser := HBoxContainer.new()
	content.add_child(chooser)
	names = OptionButton.new()
	names.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	names.fit_to_longest_item = false
	names.item_selected.connect(_selection_changed)
	chooser.add_child(names)
	apply_button = _button(chooser, "Apply", _apply)
	delete_button = _button(chooser, "Delete", _delete)
	save_button = _button(chooser, "Save current", _save_named)
	var reset := HBoxContainer.new()
	content.add_child(reset)
	default_button = _button(reset, "Restore default", _default)
	leave_button = _button(reset, "Use ordinary layout", _leave)
	status = Label.new()
	status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	content.add_child(status)
	get_viewport().size_changed.connect(reflow)
	hide()
	_refresh_names()

func _button(host: Control, caption: String, handler: Callable) -> Button:
	var button := Button.new()
	button.text = caption
	button.pressed.connect(handler)
	host.add_child(button)
	return button

func set_character(value: String, ui) -> void:
	if value == identity and ui == owner_ui: return
	clear_character()
	if not Model.valid_identity(value) or not is_instance_valid(ui): return
	identity = value
	owner_ui = ui
	profiles = model.load_profiles(identity)
	_refresh_names()

func clear_character() -> void:
	_leave_geometry()
	identity = ""
	profiles = {}
	owner_ui = null
	hide()
	if is_instance_valid(name_edit): name_edit.clear()
	_refresh_names()

func open_for(value: String, ui) -> void:
	set_character(value, ui)
	if not is_instance_valid(names): return
	status.text = "Select a layout or save this character’s current HUD." if not identity.is_empty() else "Join the world on a character to edit its HUD layouts."
	_refresh_names()
	show()
	move_to_front()
	_clamp()

func _panels() -> Dictionary:
	if not is_instance_valid(owner_ui) or not is_instance_valid(owner_ui.desktop) or not is_instance_valid(owner_ui.inventory): return {}
	var desktop = owner_ui.desktop
	var panels := {"inventory":owner_ui.inventory.ui, "character-sheet":desktop.sheet, "spellbook":desktop.book,
		"area-map":desktop.area_map, "journal":desktop.journal, "players":desktop.players}
	# CX owns its window geometry. The profile can still request open or closed.
	if owner_ui.alloy_party: panels.erase("spellbook")
	return panels

func _layout_ready() -> bool:
	return not identity.is_empty() and is_instance_valid(owner_ui) and owner_ui.presentation_enabled \
		and (owner_ui.alloy_party or is_instance_valid(owner_ui.chat_skin)) and not _panels().is_empty()

func _visible(key: String, panel: Control) -> bool:
	return panel.main_window_wanted() if key == "spellbook" else panel.wanted

func capture_layout() -> Dictionary:
	if not _layout_ready(): return {}
	var desktop = owner_ui.desktop
	var windows := {}
	var panels := _panels()
	if owner_ui.alloy_party: windows.spellbook = {"visible":desktop.alloy_spells.opened}
	for key in panels:
		var panel: Control = panels[key]
		if not is_instance_valid(panel): continue
		windows[key] = {"position":panel.hud_layout_position(), "visible":_visible(key, panel)}
	var minimap_level := int(desktop.map_frame.level)
	return Model.clean({"windows":windows, "chat":owner_ui.chat_skin.hud_layout_snapshot() if is_instance_valid(owner_ui.chat_skin) else {},
		"quickbar":desktop.quickbar.hud_layout_snapshot(), "character_height":desktop.sheet_frame.window_height,
		"map_level":minimap_level})

func _can_switch() -> bool:
	if not _layout_ready(): return false
	if not owner_ui.stock_window_eviction_ready() or owner_ui.barter.active(): return false
	if owner_ui.inventory.active_container_id() != INVALID or owner_ui.inventory.store.get("open", false): return false
	return not owner_ui.conversation.opened

func apply_layout(value: Dictionary) -> bool:
	if not _can_switch() or value.is_empty(): return false
	var next := Model.clean(value)
	var desktop = owner_ui.desktop
	var panels := _panels()
	if not active:
		for key in panels: visibility_baseline[key] = {"visible":_visible(key, panels[key])}
		if owner_ui.alloy_party: visibility_baseline.spellbook = {"visible":desktop.alloy_spells.opened}
	for key in panels:
		var panel: Control = panels[key]
		panel.set_hud_layout_position(next.windows.get(key, {}).get("position"))
		_watch_panel_size(panel, panel.hud_layout_active)
	if is_instance_valid(owner_ui.chat_skin): owner_ui.chat_skin.set_hud_chat_layout(next.chat)
	desktop.quickbar.set_hud_quickbar_layout(next.quickbar)
	desktop.sheet_frame.set_hud_character_height(next.character_height)
	if map_level_baseline < 0: map_level_baseline = desktop.map_frame.level
	desktop.map_frame.set_level(next.map_level)
	_apply_visibility(next.windows)
	active = true
	_refresh_names()
	reflow()
	return true

func _watch_panel_size(panel: Control, enabled: bool) -> void:
	if enabled == _resize_connections.has(panel): return
	if enabled:
		var callback := _reflow_resized_panel.bind(panel)
		_resize_connections[panel] = callback
		# Native skins can set the panel and its visual extent in one update.
		panel.resized.connect(callback, CONNECT_DEFERRED)
	else:
		panel.resized.disconnect(_resize_connections[panel])
		_resize_connections.erase(panel)

func _reflow_resized_panel(panel: Control) -> void:
	if active and is_instance_valid(panel) and _resize_connections.has(panel):
		panel._clamp()

func _apply_visibility(windows: Dictionary) -> void:
	var desktop = owner_ui.desktop
	var panels := _panels()
	# Close unwanted windows first before admitting the new set through ordinary owners.
	for desired in [false, true]:
		if owner_ui.alloy_party and windows.get("spellbook", {}).get("visible") == desired \
				and desktop.alloy_spells.opened != desired:
			desktop.panel(PANEL_COMMANDS.spellbook)
		for key in panels:
			var row: Dictionary = windows.get(key, {})
			if not row.has("visible") or row.visible != desired or _visible(key, panels[key]) == desired: continue
			if key == "character-sheet" and not desktop.sheet_context.is_empty(): continue
			desktop.panel(PANEL_COMMANDS[key])

func restore_default() -> bool:
	if not _layout_ready(): return false
	var windows := {}
	var panels := _panels()
	if owner_ui.alloy_party: windows.spellbook = {"visible":false}
	for key in panels: windows[key] = {"position":panels[key].default_hud_layout_position(), "visible":false}
	return apply_layout({"windows":windows, "character_height":owner_ui.desktop.sheet_frame.default_hud_height()})

func _leave_geometry() -> void:
	if not active: return
	active = false
	for panel in _resize_connections:
		if is_instance_valid(panel): panel.resized.disconnect(_resize_connections[panel])
	_resize_connections.clear()
	visibility_baseline = {}
	var restore_map_level := map_level_baseline
	map_level_baseline = -1
	if not is_instance_valid(owner_ui) or owner_ui.closed or not is_instance_valid(owner_ui.desktop): return
	var panels := _panels()
	for key in panels:
		if is_instance_valid(panels[key]): panels[key].set_hud_layout_position(null)
	if is_instance_valid(owner_ui.chat_skin): owner_ui.chat_skin.set_hud_chat_layout({})
	var desktop = owner_ui.desktop
	if is_instance_valid(desktop.quickbar): desktop.quickbar.set_hud_quickbar_layout({})
	if is_instance_valid(desktop.sheet_frame): desktop.sheet_frame.set_hud_character_height(-1.0)
	if is_instance_valid(desktop.map_frame) and restore_map_level >= 0: desktop.map_frame.set_level(restore_map_level)

func reflow() -> void:
	if not active or not is_instance_valid(owner_ui) or owner_ui.closed: return
	var panels := _panels()
	for key in panels:
		if is_instance_valid(panels[key]): panels[key]._clamp()
	if is_instance_valid(owner_ui.desktop) and is_instance_valid(owner_ui.desktop.sheet_frame):
		owner_ui.desktop.sheet_frame.reflow_hud_character_height()

func _selected_name() -> String:
	return names.get_item_text(names.selected) if names.selected > 0 else ""

func _selection_changed(_index: int) -> void:
	name_edit.text = _selected_name()
	_refresh_controls()

func _refresh_names(selection: String = "") -> void:
	if not is_instance_valid(names): return
	if selection.is_empty(): selection = _selected_name()
	names.clear()
	names.add_item("Saved layouts")
	var rows := profiles.keys()
	rows.sort_custom(func(a: String, b: String) -> bool: return a.naturalnocasecmp_to(b) < 0)
	var index := 0
	for key in rows:
		names.add_item(key)
		if key == selection: index = names.item_count - 1
	names.select(index)
	_refresh_controls()

func _refresh_controls() -> void:
	var ready := not identity.is_empty()
	names.disabled = not ready or profiles.is_empty()
	name_edit.editable = ready
	save_button.disabled = not ready
	apply_button.disabled = not ready or names.selected <= 0
	delete_button.disabled = apply_button.disabled
	default_button.disabled = not ready
	leave_button.disabled = not ready or not active

func _save_named() -> void:
	var key := Model.profile_name(name_edit.text)
	if key.is_empty():
		status.text = "Enter a layout name."
		return
	var current := capture_layout()
	if current.is_empty():
		status.text = "The HUD is still being prepared."
		return
	for existing in profiles:
		if existing.nocasecmp_to(key) == 0:
			key = existing
			break
	var updated := profiles.duplicate()
	updated[key] = current
	if not model.save_profiles(identity, updated):
		status.text = "Could not save the layout. This character can keep up to %d layouts." % Model.LIMIT
		return
	profiles = updated
	_refresh_names(key)
	name_edit.text = key
	status.text = "Saved %s." % key

func _apply() -> void:
	var key := _selected_name()
	if not profiles.has(key): return
	status.text = "Applied %s." % key if apply_layout(profiles[key]) else "Finish the current interaction before applying a layout."

func _delete() -> void:
	var key := _selected_name()
	if not profiles.has(key): return
	var updated := profiles.duplicate()
	updated.erase(key)
	if not model.save_profiles(identity, updated):
		status.text = "Could not delete the layout."
		return
	profiles = updated
	name_edit.clear()
	_refresh_names()
	status.text = "Deleted %s." % key

func _default() -> void:
	status.text = "Restored the default HUD." if restore_default() else "Finish the current interaction before restoring the default layout."

func _leave() -> void:
	if not _can_switch():
		status.text = "Finish the current interaction before leaving the layout."
		return
	var panels := visibility_baseline
	_leave_geometry()
	_apply_visibility(panels)
	_refresh_names()
	status.text = "Restored your ordinary HUD layout."

func _unhandled_key_input(event: InputEvent) -> void:
	if is_visible_in_tree() and event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_ESCAPE:
		hide()
		get_viewport().set_input_as_handled()
