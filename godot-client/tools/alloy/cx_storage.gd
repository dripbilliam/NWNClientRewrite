extends "res://tools/alloy/cx_local_window.gd"
## NWSync keeps the cache and operation authority. CX receives the visible
## inventory and returns the selected row and the revision the player saw.
signal finished

const Data = preload("res://systems/native_storage/storage_data.gd")
const Inventory = Data.Inventory
const GeneralWork = Data.GeneralWork
var _store := Data.new()
var stock_general_work: GeneralWork:
	get: return _store.stock_general_work
	set(value): _store.stock_general_work = value
var job: RefCounted:
	get: return _store.job
var task_owner: Object:
	get: return _store.task_owner
var operation_message: String:
	get: return _store.operation_message
var task: int:
	get: return _store.task
var checked: Dictionary:
	get: return _store.checked
var pending_delete: Array:
	get: return _store.pending_delete
var operation: String:
	get: return _store.operation
var result: Dictionary:
	get: return _store.result
var changed: bool:
	get: return _store.changed
var modules: bool:
	get: return _store.modules
var servers: bool:
	get: return _store.servers
var sort: int:
	get: return _store.sort
var revision := 0
var _closed := false
var _progress := -1.0

func configure(source: Dictionary, text, layout: String) -> void:
	_store.configure(source, text, layout)
	if is_inside_tree(): _setup_window()

func _advance() -> void:
	revision += 1
	_changed()

func show_storage() -> void:
	if visible or _closed: return
	refresh()
	_open_window()

func refresh() -> void:
	if _closed or not pending_delete.is_empty(): return
	_store.refresh()
	_advance()
	if task >= 0: set_process(true)

func _process(delta: float) -> void:
	if _closed: return
	if _store.poll(): _advance()
	var progress := _store.progress()
	if progress != _progress:
		_progress = progress
		_changed()
	if visible: super._process(delta)
	elif task < 0: set_process(false)

func _data() -> String:
	var sort_labels := []
	for choice in Inventory.SORT_CHOICES:
		sort_labels.append(_store.caption(choice[1], choice[2]))
	var headers := [_store.caption(112124, "Name/Manifest"), _store.caption(112125, "Origin"),
			_store.caption(112126, "Last Played"), _store.caption(112127, "Unique Data")]
	var captions := {"modules":_store.caption(112133, "Modules"), "servers":_store.caption(112134, "Servers"),
			"delete":_store.caption(112130, "Delete selected"), "clean":_store.caption(112141, "Housekeeping"),
			"close":_store.close_caption(), "confirm":_store.caption(66, "OK"), "cancel":_store.caption(67, "Cancel"),
			"title":_store.caption(112131, "Delete all selected manifests")}
	var now := int(Time.get_unix_time_from_system())
	var entries := _store.visible_rows()
	var rows := []
	for row in entries:
		var client: bool = row.store == "client"
		var help: String = ("Client cache" if client else "Installed cache") + "\n" + row.hash
		if not row.played_known: help += "\nLast played is unavailable for this download."
		rows.append({"name":row.name, "origin":row.origin if not row.origin.is_empty() else "—",
				"played":_store.played_caption(row, now), "size":_store.bytes_caption(row.unique_bytes),
				"help":help, "selectable":client, "selected":client and checked.has(row.hash)})
	var storage := {"revision":revision, "modules":modules, "servers":servers, "sort":sort,
			"sortLabels":sort_labels, "headers":headers, "rows":rows, "status":_store.status(entries),
			"summary":_store.summary(), "confirmation":_store.confirmation(), "working":not operation.is_empty(),
			"progress":_store.progress(), "canDelete":_store.can_delete(), "canClean":_store.can_clean(),
			"canClose":operation != "delete", "captions":captions}
	return JSON.stringify({"title":_store.caption(112122, "NWSync Storage Manager"), "covered":_covered, "storage":storage})

# JSON decodes integral numbers as floats. Never round an invalid index.
static func _number(value: Variant) -> int:
	if value is int: return value
	if value is float and is_finite(value) and floor(value) == value: return int(value)
	return -1

func _action(id: String, value: Variant) -> void:
	if not visible or _closed or _covered: return
	if id == "@cancel":
		if _number(value) == revision: finish()
		return
	if not operation.is_empty(): return
	if not pending_delete.is_empty():
		if id == "@confirm" and _number(value) == revision and _store.can_delete():
			_store.confirm_delete()
			_advance()
		return
	match id:
		"@modules", "@servers":
			if not value is bool: return
			_store.query(value if id == "@modules" else modules, value if id == "@servers" else servers, sort)
			refresh()
			return
		"@sort":
			var index := _number(value)
			if index < 0 or index >= Inventory.SORT_CHOICES.size(): return
			_store.query(modules, servers, index)
			refresh()
			return
		"@row":
			if not value is Dictionary or not value.get("selected") is bool or _number(value.get("revision")) != revision: return
			var row_index := _number(value.get("index"))
			var entries := _store.visible_rows()
			if row_index < 0 or row_index >= entries.size() or entries[row_index].store != "client": return
			_store.set_checked(entries[row_index], value.selected)
		"@delete":
			if _number(value) != revision or not _store.can_delete(): return
			_store.request_delete()
		"@clean":
			if _number(value) != revision or not _store.can_clean(): return
			_store.start_maintenance("housekeeping", [])
		_: return
	_advance()

func escape() -> bool:
	finish()
	return true

func finish() -> void:
	if not visible or _closed: return
	if not pending_delete.is_empty():
		pending_delete.clear()
		_advance()
		return
	if not operation.is_empty():
		if operation == "housekeeping": _store.job.abort()
		return
	dismiss()
	finished.emit()

func _release_window() -> void:
	pending_delete.clear()
	_store.save_settings()
	if task >= 0: set_process(true)

func dismiss() -> void:
	if visible: hide()
	else: _release_window()

func close() -> void:
	if _closed: return
	_closed = true
	dismiss()
	_store.close()
	set_process(false)

func _exit_tree() -> void:
	close()
