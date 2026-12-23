extends "res://tools/alloy/cx_local_window.gd"
## The same portable store and mod profile requests serve either startup
## choice. Windows supplies just the native file and directory choosers.

const Transfer = preload("res://systems/native_data/portable_preferences.gd")
var transfer_store := Transfer.new()
var mods := preload("res://systems/native_data/mod_profile_editor.gd").new()
var settings
var character := ""
var import_source := ""
var plan: Dictionary = {}
var rollback_armed := false
var _tab := 0
var _revision := 0
var _targets: Array[String] = []
var _characters: Array[String] = []
var _preview := ""
var _status := ""
var _folder_status := ""
var _picker := ""
var _profiles_requested := false

func setup(render_path: String, layout_path: String, local_settings = null) -> void:
	if is_inside_tree(): _setup_window()
	transfer_store.configure(render_path, layout_path)
	settings = local_settings
	if is_instance_valid(settings):
		settings.development_assets_status_changed.connect(_development_changed)
		_development_changed(settings.development_assets_status)
	mods.changed.connect(_changed)

func _advance() -> void:
	_revision += 1
	_changed()

func _development_changed(message: String) -> void:
	_folder_status = message
	_changed()

func open_tools() -> void:
	if visible: return
	_tab = 0
	refresh_targets()
	_reset_preview()
	if not _open_window(): get_parent().return_client_tools()

func close_top() -> void:
	if _picker.is_empty(): hide()

func _release_window() -> void:
	_picker = ""
	mods.close()
	_profiles_requested = false
	plan = {}
	import_source = ""
	_preview = ""
	_advance()

func refresh_targets() -> void:
	_targets.assign(["Settings and keybindings only"])
	_characters.assign([""])
	for row in transfer_store.hud.transfer_characters():
		_targets.append(str(row.label) + " · Include named HUD layouts")
		_characters.append(str(row.id))
	if not _characters.has(character): character = ""
	_advance()

func _change_target(index: int) -> void:
	if index < 0 or index >= _characters.size(): return
	character = _characters[index]
	if import_source.is_empty(): _reset_preview()
	else: _review_file(import_source)

func _reset_preview() -> void:
	import_source = ""
	plan = {}
	rollback_armed = false
	_preview = ""
	var recent := transfer_store.last_result()
	if transfer_store.pending(): _status = "A preference change is queued for the next launch."
	elif not recent.is_empty(): _status = str(recent.get("message", ""))
	else: _status = "Select a saved character to include named HUD layouts with your settings and keybindings."
	_advance()

func _can_apply() -> bool:
	return transfer_store.available() and not transfer_store.pending() and plan.get("ok", false) and not plan.get("changes", []).is_empty()

func _data() -> String:
	var available := transfer_store.available()
	return JSON.stringify({"title":"Client Tools", "covered":_covered, "tools":{
		"tab":_tab, "revision":_revision, "enabled":is_instance_valid(settings) and settings.development_assets_enabled,
		"folder":settings.development_assets_folder if is_instance_valid(settings) else "",
		"developmentStatus":_folder_status, "targets":_targets, "target":_characters.find(character),
		"preview":_preview, "status":_status, "canExport":available, "canImport":available,
		"canApply":_can_apply(), "canRollback":available and transfer_store.has_backup(),
		"canCancel":transfer_store.pending(), "mods":mods.data()}})

func _action(id: String, value: Variant) -> void:
	if not visible or _covered or not _picker.is_empty(): return
	if id == "@cancel":
		if value == _revision: close_top()
		return
	if id == "@tab":
		if value in [0,1,2] and value != _tab:
			_tab = int(value)
			if _tab == 2 and not _profiles_requested:
				_profiles_requested = true
				mods.request_profiles()
			_advance()
		return
	if _tab == 2:
		mods.action(id, value)
	elif _tab == 0 and is_instance_valid(settings):
		if id == "@enabled" and value is bool:
			settings.set_development_assets_enabled(value)
			_advance()
		elif id == "@folder" and value == _revision: _choose(id)
	elif _tab == 1:
		if id == "@target":
			if value is Dictionary and value.get("revision") == _revision: _change_target(int(value.index))
			return
		if value != _revision: return
		match id:
			"@export", "@import":
				if transfer_store.available(): _choose(id)
			"@rollback":
				if transfer_store.has_backup(): _review_rollback()
			"@apply": _schedule()
			"@cancelQueue": _cancel_queue()

func _choose(id: String) -> void:
	var folder := id == "@folder"
	var save := id == "@export"
	var title := "Development asset folder" if folder else "Export portable preferences" if save else "Open portable preferences"
	var mode := DisplayServer.FILE_DIALOG_MODE_OPEN_DIR if folder else DisplayServer.FILE_DIALOG_MODE_SAVE_FILE if save else DisplayServer.FILE_DIALOG_MODE_OPEN_FILE
	var filters := PackedStringArray() if folder else PackedStringArray(["*.json;Portable preferences"])
	_picker = id
	var error := DisplayServer.file_dialog_show(title, settings.development_assets_folder if folder else "",
		"NWNAnalog-preferences.json" if save else "", false, mode, filters,
		_chosen.bind(id, view), get_window().get_window_id())
	if error != OK:
		_picker = ""
		if folder: _folder_status = "Could not open the folder chooser."
		else: _status = "Could not open the file chooser."
		_advance()

func _chosen(ok: bool, paths: PackedStringArray, _filter: int, id: String, owner: int) -> void:
	if not visible or view != owner or _picker != id: return
	_picker = ""
	if not ok or paths.size() != 1 or not paths[0].is_absolute_path(): return
	if _pre <= 0 or _renderer._main_view != _pre or get_tree().get("closing"): return
	match id:
		"@folder": settings.set_development_assets_folder(paths[0])
		"@export": _export_file(paths[0])
		"@import": _review_file(paths[0])
	_advance()

func _export_file(path: String) -> void:
	if path.get_extension().to_lower() != "json":
		_status = "Choose a JSON filename for the export."
		return
	var bundle := transfer_store.export_bundle(character)
	if not bundle.ok: _status = str(bundle.message)
	elif transfer_store.store_text(path, bundle.text) != OK: _status = "The preference export could not be written."
	else: _status = "Exported portable preferences."

func _review_file(path: String) -> void:
	import_source = path
	_review(transfer_store.inspect_file(path, character, not character.is_empty()), false)

func _review_rollback() -> void:
	import_source = ""
	_review(transfer_store.inspect_rollback(), true)

func _review(value: Dictionary, rollback: bool) -> void:
	plan = value
	rollback_armed = rollback
	var review := Transfer.preview(value)
	_preview = review.text
	_status = review.status
	_advance()

func _schedule() -> void:
	if not _can_apply(): return
	var saved := transfer_store.stage_rollback() if rollback_armed else transfer_store.stage_import(plan)
	_status = ("Rollback queued for the next launch." if rollback_armed else "Import queued for the next launch.") if saved else "The change could not be queued."
	if saved:
		plan = {}
		import_source = ""
	_advance()

func _cancel_queue() -> void:
	if not transfer_store.pending(): return
	_status = "Cancelled the queued change." if transfer_store.cancel_pending() else "The queued change could not be cancelled."
	_advance()
