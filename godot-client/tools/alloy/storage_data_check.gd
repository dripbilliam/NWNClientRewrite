extends SceneTree

# Exercise the storage owner and real inventory worker without a window or
# installed database. All files live in a newly created, private test folder.
const Storage = preload("res://tools/alloy/cx_storage.gd")
const Inventory = preload("res://systems/native_storage/native_storage_inventory.gd")
const Maintenance = preload("res://systems/native_storage/nwsync_storage_maintenance.gd")
const Sync = preload("res://systems/native_data/nwsync_store.gd")

var _failed := false
var _folder := ""
var _files := {}
var _stock: Dictionary
var _beta := ""

func _initialize() -> void:
	_run.call_deferred()

func _expect(ok: bool, reason: String) -> void:
	if ok: return
	_failed = true
	printerr("Storage data: " + reason)

func _write(relative: String, bytes: PackedByteArray) -> void:
	var path := _folder.path_join(relative)
	if FileAccess.file_exists(path):
		_expect(false, "fixture path already exists")
		return
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		_expect(false, "fixture write unavailable")
		return
	_files[path] = bytes
	file.store_buffer(bytes)
	_expect(file.get_error() == OK, "fixture write failed")
	file.close()

func _blob(text: String) -> PackedByteArray:
	var raw := text.to_ascii_buffer()
	var blob := "NSYC".to_ascii_buffer()
	blob.resize(16)
	blob.encode_u32(4, 3)
	blob.encode_u32(8, 0)
	blob.encode_u32(12, raw.size())
	blob.append_array(raw)
	var digest := Sync.sha1(raw)
	_write("objects/" + digest, blob)
	var entry := digest.hex_decode()
	entry.resize(24)
	entry.encode_u32(20, raw.size())
	var name := PackedByteArray()
	name.resize(16)
	name.fill(0)
	for i in raw.size(): name[i] = raw[i]
	entry.append_array(name)
	entry.resize(42)
	entry.encode_u16(40, 10)
	return entry

func _manifest(label: String, played: int, shared: PackedByteArray) -> String:
	var bytes := "NSYM".to_ascii_buffer()
	bytes.resize(16)
	bytes.encode_u32(4, 3)
	bytes.encode_u32(8, 2)
	bytes.encode_u32(12, 0)
	bytes.append_array(shared)
	bytes.append_array(_blob(label.to_lower()))
	var hash := Sync.sha1(bytes)
	_write("manifests/" + hash, bytes)
	var record := {"version": 1, "name": label, "played": played,
		"origin": "https://fixture.invalid/source?omitted#hidden"}
	_write("storage/" + hash + ".json", JSON.stringify(record).to_utf8_buffer())
	return hash

func _prepare() -> void:
	var shared := _blob("shared")
	_beta = _manifest("Beta", 10, shared)
	_manifest("Alpha", 30, shared)
	_blob("orphan")
	# Feed the normal installed metadata decoder one read-only module.
	var bytes := PackedByteArray()
	bytes.resize(12 + Inventory.STOCK_ROW_BYTES)
	bytes.fill(0)
	bytes.encode_u32(0, 1)
	bytes.encode_u64(4, 32)
	var hash := Sync.sha1("module".to_ascii_buffer()).to_ascii_buffer()
	for i in hash.size(): bytes[12 + i] = hash[i]
	bytes.encode_u32(12 + 40, 1)
	bytes.encode_u64(12 + 52, 20)
	bytes.encode_u64(12 + 60, 32)
	var name := "Gamma".to_ascii_buffer()
	for i in name.size(): bytes[12 + 68 + i] = name[i]
	_stock = Inventory.decode_stock(bytes)
	_expect(_stock.rows.size() == 1 and _stock.rows[0].module, "stock module decode")
	_expect(Inventory.decode_stock(bytes.slice(0, bytes.size() - 1)).has("error"), "truncated stock row accepted")
	_expect(Maintenance.cache_root({"cacheDirectory": _folder, "nativeDirectory": _folder}).is_empty(),
		"installed directory allowed for maintenance")

func _read(panel: Storage) -> bool:
	var deadline := Time.get_ticks_msec() + 10000
	while panel.task >= 0 and Time.get_ticks_msec() < deadline:
		panel._process(0.0)
		if panel.task >= 0: await process_frame
	if panel.task >= 0 or panel.result.is_empty():
		_expect(false, "inventory did not complete")
		return false
	return true

func _data(panel: Storage) -> Dictionary:
	var result: Variant = JSON.parse_string(panel._data())
	if result is Dictionary and result.get("storage") is Dictionary: return result.storage
	_expect(false, "missing storage registration")
	return {}

func _view(panel: Storage, expected: Array) -> bool:
	if not await _read(panel): return false
	# The worker reads private NSYM files. Supply the other store at the
	# decoded metadata boundary, without opening a helper or user database.
	var inventory := panel.result
	inventory.rows.append_array(_stock.rows)
	inventory.stock_bytes = _stock.bytes
	var data := _data(panel)
	var names: Array = data.get("rows", []).map(func(row): return row.name)
	_expect(names == expected and data.get("revision") == panel.revision, "wrong visible rows or revision")
	return names == expected

func _row(panel: Storage, index: int, revision: int, selected := true) -> void:
	panel._action("@row", {"revision": float(revision), "index": float(index), "selected": selected})

func _exercise(panel: Storage) -> void:
	panel.visible = true
	panel.refresh()
	if not await _view(panel, ["Beta", "Gamma", "Alpha"]): return
	var initial := _data(panel)
	_expect(panel.result.owned_bytes == 85 and panel.result.reclaimable_bytes == 22
		and initial.canClean and not initial.canDelete and initial.canClose, "compressed or reclaimable totals")
	_expect(initial.rows[0].origin == "fixture.invalid/source" and initial.rows[0].selectable
		and not initial.rows[1].selectable and not initial.rows[1].selected, "origin privacy or stock editability")
	_expect(initial.rows[0].get("size") == "20 B" and initial.rows[2].get("size") == "21 B", "shared blob counted as unique")
	var first := panel.revision
	panel._action("@sort", 1.5)
	panel._action("@row", {"revision": first, "index": 0.5, "selected": true})
	panel._action("@row", {"revision": first, "index": 0, "selected": 1})
	_expect(panel.revision == first and panel.checked.is_empty() and panel.sort == 0, "malformed events accepted")
	_row(panel, 1, panel.revision)
	_row(panel, -1, panel.revision)
	_row(panel, 3, panel.revision)
	panel._action("@delete", panel.revision)
	_expect(panel.checked.is_empty() and panel.pending_delete.is_empty() and panel.task < 0, "invalid selection admitted")
	_row(panel, 0, panel.revision)
	var checked := _data(panel)
	_expect(panel.checked.keys() == [_beta] and checked.rows[0].selected and checked.canDelete, "client selection")
	panel.refresh()
	panel._action("@delete", panel.revision)
	_expect(panel.task >= 0 and panel.pending_delete.is_empty() and not _data(panel).canDelete,
		"pending inventory allowed deletion")
	if not await _view(panel, ["Beta", "Gamma", "Alpha"]): return
	_expect(panel.checked.keys() == [_beta], "refresh lost current client selection")
	panel._action("@delete", panel.revision - 1)
	_expect(panel.pending_delete.is_empty(), "stale deletion prompt")
	panel._action("@delete", panel.revision)
	_expect(panel.pending_delete == [_beta] and not _data(panel).confirmation.is_empty(), "missing confirmation")
	_row(panel, 2, panel.revision)
	_expect(panel.checked.keys() == [_beta] and panel.pending_delete == [_beta], "selection changed under confirmation")
	panel._action("@cancel", panel.revision - 1)
	_expect(panel.visible and panel.pending_delete == [_beta], "stale cancel dismissed current confirmation")
	panel._action("@cancel", panel.revision)
	_expect(panel.visible and panel.pending_delete.is_empty() and _data(panel).confirmation.is_empty()
		and panel.checked.keys() == [_beta] and panel.operation.is_empty() and panel.task < 0, "cancel started maintenance or closed storage")
	var previous := panel.revision
	panel._action("@sort", 1)
	if not await _view(panel, ["Alpha", "Gamma", "Beta"]): return
	_row(panel, 0, previous)
	_expect(panel.revision != previous and panel.checked.is_empty(), "stale row selected another manifest")
	panel._action("@sort", 2)
	if not await _view(panel, ["Alpha", "Beta", "Gamma"]): return
	panel._action("@sort", 3)
	if not await _view(panel, ["Gamma", "Beta", "Alpha"]): return
	_row(panel, 1, panel.revision)
	_row(panel, 1, panel.revision, false)
	_expect(panel.checked.is_empty() and not _data(panel).canDelete, "unchecked manifest remained selected")
	panel._action("@servers", false)
	if not await _view(panel, ["Gamma"]): return
	panel._action("@modules", false)
	if not await _view(panel, []): return
	_expect(not _data(panel).status.is_empty(), "empty filter result missing status")
	panel._action("@servers", true)
	if not await _view(panel, ["Beta", "Alpha"]): return
	panel._action("@cancel", panel.revision)
	_expect(not panel.visible and panel.task < 0, "close retained screen")
	_row(panel, 0, panel.revision)
	_expect(panel.checked.is_empty(), "closed owner accepted selection")

func _reopen(sources: Dictionary, layout: String) -> void:
	var panel := Storage.new()
	panel.configure(sources, null, layout)
	_expect(panel.sort == 3 and panel.servers and not panel.modules, "private query settings did not survive close")
	_write("manifests/" + "f".repeat(40), "invalid".to_ascii_buffer())
	panel.visible = true
	panel.refresh()
	if await _read(panel):
		var data := _data(panel)
		_expect(panel.result.owned_bytes == -1 and panel.result.reclaimable_bytes == -1
			and not panel.result.notes.is_empty() and not data.canClean, "unreadable manifest allowed cleanup")
	panel.refresh()
	panel.close()
	_expect(panel.task < 0 and not panel.visible and panel.operation.is_empty(), "close retained inventory worker")
	panel.free()

func _run() -> void:
	var base := ProjectSettings.globalize_path("res://../.cache/alloy-host").simplify_path()
	_folder = base.path_join("storage-check-%d-%d" % [OS.get_process_id(), Time.get_ticks_usec()])
	if DisplayServer.get_name() != "headless" or DirAccess.make_dir_recursive_absolute(base) != OK \
			or DirAccess.make_dir_absolute(_folder) != OK:
		printerr("Storage data check requires headless mode and a fresh repository cache folder")
		quit(1)
		return
	var dirs := ["manifests", "objects", "storage"]
	for name in dirs:
		_expect(DirAccess.make_dir_absolute(_folder.path_join(name)) == OK, "create cache subdirectory")
	var layout := _folder.path_join("layout.cfg")
	var sources := {"cacheDirectory": _folder, "nativeDirectory": "", "helper": ""}
	if not _failed: _prepare()
	if not _failed:
		var panel := Storage.new()
		panel.configure(sources, null, layout)
		await _exercise(panel)
		panel.close()
		panel.free()
		if not _failed: await _reopen(sources, layout)
	# Only remove the exact files this invocation created, after all reads.
	for path: String in _files:
		_expect(FileAccess.get_file_as_bytes(path) == _files[path], "fixture altered")
		_expect(DirAccess.remove_absolute(path) == OK, "test file cleanup")
	if FileAccess.file_exists(layout): _expect(DirAccess.remove_absolute(layout) == OK, "private layout cleanup")
	for name in dirs:
		_expect(DirAccess.remove_absolute(_folder.path_join(name)) == OK, "subdirectory cleanup")
	_expect(DirAccess.remove_absolute(_folder) == OK, "private folder cleanup")
	if not _failed: print("Alloy storage data verified")
	quit(1 if _failed else 0)
