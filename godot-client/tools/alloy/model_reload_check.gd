extends "res://tools/alloy/tile_pixels_check.gd"

const Watcher := preload("res://systems/native_data/development_asset_reload.gd")
const Objects := preload("res://systems/native_render/object_stream.gd")
const TILE := "ttr01_g01_01"
const MDL := TILE + ".mdl"
const WOK := TILE + ".wok"

# A tile edit must not trigger an unrelated gameplay instance refresh.
class ObservedWorld extends "res://systems/native_render/live_world_pending_appearances.gd":
	var refreshes := 0
	func refresh_development_instance(id: int, resources: Dictionary) -> void:
		refreshes += 1
		super.refresh_development_instance(id, resources)

var _catalog := Catalog.new()
var _world := ObservedWorld.new()
var _terrain := AreaStream.new()
var _watch := Watcher.new()
var _folder: String
var _original: PackedByteArray
var _original_wok: PackedByteArray
var _missing_child := "--missing-child" in OS.get_cmdline_user_args()

func _admit_chest() -> bool:
	# The legacy watcher iterates world.instances even for a tile edit.
	var chest := {"id":742, "objectType":9, "areaId":37, "nativeLifetime":2, "clientKnownLifetime":2,
		"replicated":{"position":[7,5,0], "orientation":[0,1,0], "appearance":7, "field264":true, "animation":76}}
	_world.receive_delta([chest], [], -1)
	var stream := Objects.new()
	var keys := {742:_world.desired[742].key}
	stream.publication_keys = keys
	stream.admission_parent = _world
	stream.entry_publication_allowed = _world.can_publish_entry_object.bind(-1)
	_world.add_child(stream)
	stream.configure(_catalog.fork(), _world.pool, [chest], 37, "")
	_world.batches.append({"owner":stream, "actors":false, "keys":keys})
	var deadline := Time.get_ticks_msec() + 20000
	while not _world.batches.is_empty() and Time.get_ticks_msec() < deadline:
		_world._profile_process(0.0)
		await process_frame
	return _check(_world.instances.has(742) and _world.batches.is_empty() and _world.stats.errors.is_empty(),
		"missing active gameplay instance " + str(_world.stats.errors))

func _write_edit(filename: String, bytes: PackedByteArray) -> bool:
	var path := _folder.path_join(filename)
	if bytes.is_empty(): return _check(DirAccess.remove_absolute(path) == OK, "delete " + filename)
	var file := FileAccess.open(path, FileAccess.WRITE)
	if not _check(file != null, "open " + filename): return false
	var written := file.store_buffer(bytes)
	file.close()
	return _check(written, "write " + filename)

func _settle(queued := false) -> bool:
	var deadline := Time.get_ticks_msec() + 20000
	while Time.get_ticks_msec() < deadline:
		if _watch.pending.is_empty() and _watch.task < 0 and (queued or not _watch.is_processing()):
			return true
		await process_frame
	return _check(false, "watcher did not settle " + _watch.last_status)

func _verify(calls: int, walks: int, children: int, mdl: PackedByteArray, wok: PackedByteArray) -> bool:
	# Let CX consume its edits and verify the live part slots and mesh
	# ranges on each tile. No dynamic or static props were sent to CX.
	var check: String = ClassDB.class_call_static(BACKEND, &"check_static_count", GENERATION, 0, 0)
	if not _check(check.is_empty(), "reloaded tile residency " + check): return false
	var live := _stats()
	var reloads: Dictionary = live.get("modelReload", {})
	if not _check(live.get("generation") == GENERATION and live.get("tiles") == 2 and live.get("presents") == 0
			and reloads.get("calls") == calls and reloads.get("swapped") == calls * 2
			and reloads.get("tiles") == (calls - walks) * 2 and reloads.get("walkmeshes") == walks * 2
			and reloads.get("statics") == 0 and reloads.get("children") == children,
			"CX replacements after %d edits %s / %s" % [calls, reloads, _watch.last_status]): return false
	if not _check(not _terrain.has_method("refresh_development_tile_model") and "_development_tile_reload" not in _terrain
			and not _terrain.has_method("refresh_server_texture") and _world.refreshes == 0 and _world.instances.has(742)
			and _terrain.instances.is_empty() and _terrain.requests.is_empty() and _terrain.assets.serial == 0
			and _watch.presentation.is_empty() and _watch.queued_refresh.is_empty(), "legacy reload work"): return false
	var resident := 0
	for type: int in [2002, 2016]:
		var expected := mdl if type == 2002 else wok
		var installed := _original if type == 2002 else _original_wok
		var key := TILE + ":" + str(type)
		if not _check(_catalog.get_resource(TILE, type) == expected and _catalog.failure.is_empty(),
				"wrong catalog winner " + key): return false
		if expected == installed:
			if not _check(not _watch.entries.has(key), "retained override " + key): return false
		else:
			resident += expected.size()
			if not _check(_watch.entries.get(key, {}).get("bytes") == expected, "bad resident bytes " + key): return false
	return _check(_watch.resident_bytes == resident, "resident byte count")

func _result(accepted: bool) -> bool:
	if not await _settle(): return false
	var prefix := "Accepted" if accepted else "Alloy reload failed. Restored the previous catalog entry for "
	return _check(_watch.last_status.begins_with(prefix) and _watch._alloy_edits.is_empty(),
		"unexpected watch result " + _watch.last_status)

func _edit(filename: String, bytes: PackedByteArray, accepted := true) -> bool:
	if not _write_edit(filename, bytes): return false
	_watch.receive({"directory":_folder, "files":[filename]})
	return await _result(accepted)

func _missing_child_edit(nested: PackedByteArray) -> bool:
	# The ordinary test loads this same installed root with two fx_ref
	# attachments per cell. Only the child binding changes for this visit.
	const CHILD := "fx_ref"
	const ABSENT := "audit_no_child"
	if not _check(_catalog.has_resource(CHILD, 2002) and not _catalog.has_resource(ABSENT, 2002)
			and _catalog.apply_resource_alias("S", 2002, CHILD, ABSENT)
			and not _catalog.has_resource(CHILD, 2002)
			and _catalog.get_resource("tde01_s17_01", 2002) == nested, "isolate missing child"): return false
	if not _write_edit(MDL, nested): return false
	_watch.receive({"directory":_folder, "files":[MDL]})
	if not await _settle(): return false
	var status := _watch.last_status.to_lower()
	print("CX missing child response ", _watch.last_status)
	if not _check(status.begins_with("alloy applied ") and status.contains(TILE) and status.contains("with errors")
			and (status.contains(CHILD) or status.contains(ABSENT)) and _watch._alloy_edits.is_empty(),
			"missing child was not reported on the applied root " + _watch.last_status): return false
	if not _verify(5, 2, 0, nested, _original_wok): return false
	# CX can encounter the missing link during replacement. Retire this
	# world immediately, without a recovery reload or reuse of the old tree.
	return _check(_world.refreshes == 0 and _terrain.assets.serial == 0
			and _watch.presentation.is_empty() and _watch.queued_refresh.is_empty(), "legacy child reload")

const MATERIAL := "ttr01_grass02"
const MTR := MATERIAL + ".mtr"

func _material_result(calls: int, tiles: int) -> bool:
	var check: String = ClassDB.class_call_static(BACKEND, &"check_static_count", GENERATION, 0, 0)
	if not _check(check.is_empty(), "material reload residency " + check): return false
	var current: Dictionary = _stats().modelReload
	print("CX material edit ", current)
	return _check(current.calls == calls and current.tiles == tiles and current.swapped == tiles
			and current.children == 0 and current.walkmeshes == 0 and current.statics == 0
			and _world.refreshes == 0 and _watch.presentation.is_empty() and _watch.queued_refresh.is_empty()
			and _watch._alloy_alias_keys.is_empty(), "unexpected material reload " + str(current))

func _material_edits() -> bool:
	# The installed TTR01_G01_01 cells use the same grass texture without an MTR.
	if not _check(_catalog.has_resource(MATERIAL, 2033) and not _catalog.has_resource(MATERIAL, 2072),
			"unexpected installed grass material"): return false
	for bad in [[GENERATION - 1, [MATERIAL]], [GENERATION, [""]], [GENERATION, [7]]]:
		var rejected: String = ClassDB.class_call_static(BACKEND, &"reload_models", bad[0], [], bad[1], [])
		if not _check(not rejected.is_empty() and rejected != "area_pending", "accepted stale or invalid material"): return false
	var mismatch: String = ClassDB.class_call_static(BACKEND, &"reload_models", GENERATION, [], [MATERIAL], ["other"])
	if not _check(mismatch.contains("changed material"), "unrelated texture reset accepted " + mismatch): return false
	var simple := "renderhint none\n".to_ascii_buffer()
	var tangent := "renderhint normaltangents\n".to_ascii_buffer()
	if not await _edit(MTR, simple) or not _material_result(1, 0): return false
	if not await _edit(MTR, tangent) or not _material_result(2, 2): return false
	if not await _edit(MTR, tangent + "\n".to_ascii_buffer()) or not _material_result(3, 2): return false
	# Redirect another live surface to the same file. Only its changed logical
	# resref should reach CX. Exercise the server visual alias as well as MTR.
	for change in [["S",Catalog.VISUAL_ALIAS_TYPE,4], ["C",2072,5]]:
		var source := "ttr01_stone06"
		if not _check(_catalog.apply_resource_alias(change[0], change[1], source, MATERIAL), "grass alias"): return false
		_watch.reload_alloy_alias(_catalog, _world, source, 2072, change[1] == Catalog.VISUAL_ALIAS_TYPE)
		if not await _settle() or not _material_result(change[2], 4): return false
	if not _catalog.apply_resource_alias("C", Catalog.VISUAL_ALIAS_TYPE, "ttr01_stone06"): return false
	if not await _edit(MTR, PackedByteArray()) or not _material_result(6, 4): return false
	if not _check(_watch.resident_bytes == 0 and _watch.entries.is_empty() and not _catalog.has_resource(MATERIAL, 2072),
			"deleted material remained in the catalog"): return false
	print("CX material-only model reload verified")
	return true

func _exercise() -> bool:
	var ramp := _catalog.get_resource("ttr01_a02_01", 2002)
	var replacement_wok := _catalog.get_resource("ttr01_a02_01", 2016)
	var nested := _catalog.get_resource("tde01_s17_01", 2002)
	if not _check(not ramp.is_empty() and not replacement_wok.is_empty() and not nested.is_empty()
			and ramp != _original and replacement_wok != _original_wok, "installed replacement resources"): return false
	var corrupt := PackedByteArray([0, 0, 0, 0, 1, 2, 3])
	if not _write_edit(MDL, corrupt): return false
	_watch.alloy_output = true
	_watch.configure(_catalog, _world, _folder, "", [MDL])
	if not await _settle(true): return false
	var pending: String = ClassDB.class_call_static(BACKEND, &"reload_models", GENERATION, [TILE], [], [])
	if not _check(pending == "area_pending" and _watch.last_status.begins_with("Queued")
			and _watch._alloy_edits.size() == 1 and _watch.entries.is_empty() and _watch.resident_bytes == 0
			and _catalog.get_resource(TILE, 2002) == _original, "pre-grid edit escaped " + _watch.last_status): return false
	for step in 3:
		var error := _terrain.publish_alloy_tiles(GENERATION)
		if not _check(error.is_empty(), "publish tiles " + error): return false
		if _terrain.alloy_tiles_ready: break
	if not _check(_terrain.alloy_tiles_ready, "unfinished terrain grid"): return false
	if not await _result(false): return false
	var stale: String = ClassDB.class_call_static(BACKEND, &"reload_models", GENERATION - 1, [TILE], [], [])
	if not _check(stale.contains("stale area"), "stale reload " + stale): return false
	if not _verify(0, 0, 0, _original, _original_wok): return false
	if "--material" in OS.get_cmdline_user_args(): return await _material_edits()
	if not await _edit(MDL, ramp): return false
	if not _verify(1, 0, 0, ramp, _original_wok): return false
	if not await _edit(MDL, corrupt, false): return false
	if not _verify(1, 0, 0, ramp, _original_wok): return false
	# Installed tiles embed AABBs. Remove that condition for the external
	# WOK test, using the same two cells and their installed WOK resource.
	var quad := MODEL.replace("auditquad", TILE).replace("{size}", "4").replace("replace_tex", "tcn01_stone20").to_ascii_buffer()
	if not await _edit(MDL, quad): return false
	if not _verify(2, 0, 0, quad, _original_wok): return false
	if not await _edit(WOK, replacement_wok): return false
	if not _verify(3, 1, 0, quad, replacement_wok): return false
	if not await _edit(WOK, PackedByteArray()): return false
	if not _verify(4, 2, 0, quad, _original_wok): return false
	if _missing_child: return await _missing_child_edit(nested)
	if not await _edit(MDL, nested): return false
	if not _verify(5, 2, 4, nested, _original_wok): return false
	_watch.restore_installed()
	if not await _result(true): return false
	return _verify(6, 2, 0, _original, _original_wok)

func _prepare(install: String) -> bool:
	if not _check(_catalog.mount_install(install), "installed catalog " + _catalog.failure): return false
	_catalog.build_resource_index()
	_original = _catalog.get_resource(TILE, 2002)
	_original_wok = _catalog.get_resource(TILE, 2016)
	if not _check(not _original.is_empty() and not _original_wok.is_empty(), "installed tile resources"): return false
	_world.catalog = _catalog
	_world.set_meta(&"alloy_world_output", true)
	_world.generation = GENERATION
	_world.area_id = 37
	_world.pool.cooperative_templates = true
	root.add_child(_world)
	_world.set_process(false)
	if not await _admit_chest(): return false
	_world.terrain = _terrain
	_terrain.assets = AreaStream.Assets.new()
	_terrain.add_child(_terrain.assets)
	_terrain.assets.catalog = _catalog
	var raw := _catalog.get_resource("lightcolor", 2017)
	_terrain.light_table = Definition.TwoDA.new().parse(Definition.Binary.new(raw).text(0, raw.size()))
	var parser := Definition.new()
	_terrain.definition = parser.load_network(_catalog.fork(), {"resRef":"reload", "tileset":"ttr01",
		"width":2, "height":1, "tiles":[{"fields":{"14":50, "18":0, "24":0, "2c":255}},
			{"fields":{"14":50, "18":0, "24":1, "2c":255}}]}, true)
	if not _check(not _terrain.definition.is_empty() and _terrain.definition.tiles[0].model == TILE
			and _terrain.definition.tiles[1].model == TILE, "installed tile mapping " + parser.failure): return false
	root.add_child(_watch)
	if not GDExtensionManager.is_extension_loaded(EXTENSION):
		if not _check(GDExtensionManager.load_extension(EXTENSION) == GDExtensionManager.LOAD_STATUS_OK,
				"load Alloy extension"): return false
	return _check(ClassDB.class_has_method(BACKEND, &"reload_models"), "missing reload_models") and _start_offscreen(0)

func _initialize() -> void:
	call_deferred("_run_reload")

func _run_reload() -> void:
	var install := OS.get_environment("NWNANALOG_CATALOG_TEST_INSTALL")
	_folder = ProjectSettings.globalize_path("res://.cache/alloy").path_join(
		"model-reload-%d-%d" % [OS.get_process_id(), Time.get_ticks_usec()])
	var created := _check(not install.is_empty() and DisplayServer.get_name() == "headless"
		and OS.get_environment("NWNANALOG_ALLOY_OFFSCREEN_CHECK") == "1", "headless installed offscreen test required") \
		and _check(not DirAccess.dir_exists_absolute(_folder) and DirAccess.make_dir_recursive_absolute(_folder) == OK,
			"create isolated dev directory")
	if created and await _prepare(install):
		var error := _terrain.begin_alloy_area(GENERATION, false)
		if _check(error.is_empty(), "begin_area " + error):
			error = ClassDB.class_call_static(BACKEND, &"grass_options", GENERATION, 0, 900.0, 225.0, 0.0, 0.0, 0)
			if _check(error.is_empty(), "grass_options " + error): _finished = await _exercise()
			_watch.close()
			if _call(&"retire"):
				var retired := _stats()
				var models: Dictionary = retired.get("modelRetirement", {})
				_check_scene_retirement(retired)
				_check(retired.get("tiles") == 0 and retired.get("textureReferences") == 0 and models.get("before", 0) > 0
					and models.before == models.evicted and models.remaining == 0 and models.indexed == 0 and models.held == [],
					"reload owners survived retirement " + str(models))
				error = ClassDB.class_call_static(BACKEND, &"reload_models", GENERATION, [TILE], [], [])
				_check(error == "area_pending", "retired area accepted reload " + error)
		_call(&"shutdown")
	_watch.free()
	_world.close()
	_world.free()
	_terrain.free()
	if created:
		for filename in [MDL, WOK, MTR]:
			var path := _folder.path_join(filename)
			if FileAccess.file_exists(path): _check(DirAccess.remove_absolute(path) == OK, "remove " + filename)
		_check(DirAccess.remove_absolute(_folder) == OK, "remove isolated dev directory")
	if not _failed and _check(_finished, "incomplete model reload sequence"):
		if "--material" in OS.get_cmdline_user_args(): print("CX material edits retired")
		elif _missing_child: print("Alloy missing child reload reported and retired")
		else: print("Alloy model reload verified, two installed tiles, 8 MDL and 4 WOK replacements, four nested references released")
	quit(1 if _failed else 0)
