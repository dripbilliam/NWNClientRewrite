extends Node

signal status_changed(message: String)

const Assets = preload("res://systems/native_data/asset_service.gd")
const SafeLoose = preload("res://systems/native_data/loose_index.gd")
const MaterialRecipe = preload("res://systems/native_data/programmed_material_recipe.gd")
const Types = {"tga":3, "dds":2033, "ktx":2073, "mdl":2002, "mtr":2072, "txi":2022, "ttf":2074}
const Rasters = [3, 2033, 2073]
const RASTER_EXTENSIONS = ["tga", "dds", "ktx"]
const FONT_OWNERS := &"native_development_font_owners"
const MAX_ASSET_BYTES := 12 * 1024 * 1024
const MAX_RESIDENT_BYTES := 64 * 1024 * 1024
const MAX_FILES := 512
const READ_BATCH := 4
const REFRESH_BATCH := 32

var catalog
var world
var directory := ""
var pending: Dictionary = {}
var versions: Dictionary = {}
var retained_raster_removals: Dictionary = {}
var waiting_materials: Dictionary = {}
var entries: Dictionary = {}
var scan_results: Array[Dictionary] = []
var revisions := 0
var task := -1
var resident_bytes := 0
var names := RegEx.new()
var presentation: Array = []
var presentation_cursor := 0
var queued_refresh: Dictionary = {}
var last_status := ""

func _init() -> void:
	names.compile("^[a-z0-9_-]{1,32}\\.(?:tga|dds|ktx|mdl|mtr|txi|ttf)$")
	set_process(false)

func configure(source, target_world, absolute_directory: String, _cache_path: String, initial_files: Array = []) -> void:
	if source == null or absolute_directory.is_empty() or not absolute_directory.is_absolute_path():
		return
	var verified := absolute_directory.simplify_path()
	if not DirAccess.dir_exists_absolute(verified) or not SafeLoose.profile_path_safe(verified):
		_report("The development asset folder is unavailable.")
		return
	if catalog == source:
		var carried := {}
		for filename in initial_files:
			if filename is String and names.search(filename.to_lower()) != null:
				var resref: String = filename.get_basename().to_lower()
				var type := int(Types[filename.get_extension().to_lower()])
				carried[resref + ":" + str(type)] = true
		_restore_installed_except(carried)
	else:
		close()
		catalog = source
	set_world(target_world)
	directory = verified
	_report("Watching development assets.")
	_queue(initial_files)

func receive(message: Dictionary) -> void:
	if directory.is_empty() or str(message.get("directory","")).simplify_path().replace("\\","/").to_lower() != directory.replace("\\","/").to_lower():
		return
	if message.has("error"):
		_report(str(message.error))
		return
	var files: Variant = message.get("files")
	if files is Array: _queue(files)

func _queue(files: Array) -> void:
	if files.size() > MAX_FILES:
		_report("The development asset update exceeds its file limit.")
		return
	for filename in files:
		if not filename is String or names.search(filename.to_lower()) == null:
			continue
		var key: String = filename.to_lower()
		if not pending.has(key) and pending.size() >= MAX_FILES:
			_report("The development asset queue is full.")
			break
		revisions += 1
		pending[key] = filename
		versions[key] = revisions
	if not pending.is_empty(): set_process(true)

func _process(_delta: float) -> void:
	if task >= 0 and WorkerThreadPool.is_task_completed(task):
		WorkerThreadPool.wait_for_task_completion(task)
		task = -1
		_publish(scan_results)
		scan_results = []
	if task < 0 and not pending.is_empty():
		_prepare_next()
	_refresh_scene()
	if task < 0 and pending.is_empty() and not _has_scene_work():
		set_process(false)

func _prepare_next() -> void:
	var requests: Array[Dictionary] = []
	for key: String in pending.keys():
		if not pending.has(key): continue
		var siblings: Dictionary = {}
		siblings[key] = pending[key]
		if key.get_extension() in RASTER_EXTENSIONS:
			# A related edit can replace bytes kept after an earlier deletion.
			# Treat those retries and this event as one bounded read group.
			for extension: String in RASTER_EXTENSIONS:
				var sibling := key.get_basename() + "." + extension
				var filename: String = pending.get(sibling, retained_raster_removals.get(sibling, ""))
				if not filename.is_empty(): siblings[sibling] = filename
		if requests.size() + siblings.size() > READ_BATCH: break
		for sibling: String in siblings:
			if not pending.erase(sibling):
				revisions += 1
				versions[sibling] = revisions
			requests.append({"filename":siblings[sibling], "version":versions[sibling]})
	var selected := directory
	var prior := entries.duplicate()
	var baseline = catalog.development_candidate({})
	task = WorkerThreadPool.add_task(func() -> void:
		var output: Array[Dictionary] = []
		var decoder := Assets.new()
		for row in requests:
			output.append(_prepare_file(selected, row, prior, baseline, decoder))
		_validate_raster_removals(output, prior, baseline, decoder)
		_validate_material_inputs(output, prior, baseline, decoder)
		decoder.free()
		scan_results = output, false, "Development asset validation")

static func _prepare_file(base: String, row: Dictionary, prior: Dictionary, baseline, decoder: Node) -> Dictionary:
	var filename: String = row.filename
	var name := filename.get_basename().to_lower()
	var type := int(Types[filename.get_extension().to_lower()])
	var key := name + ":" + str(type)
	var result := {"filename":filename, "name":name, "type":type, "key":key,
		"version":row.version, "entry":{}, "error":""}
	var path := base.path_join(filename)
	if not SafeLoose.profile_path_safe(base) or not SafeLoose.profile_path_safe(path):
		result.error = "The selected development asset path changed."
		return result
	if not FileAccess.file_exists(path):
		if not prior.has(key): return result
		if type in Rasters:
			result.removed_raster = true
			return result
		if not baseline.has_resource(name, type):
			result.error = "The file was deleted and no replacement is available."
			return result
		var fallback: PackedByteArray = baseline.get_resource(name, type)
		result.error = baseline.failure if not baseline.failure.is_empty() else _validate(decoder, fallback, type)
		if result.error.is_empty():
			if type == 2074: result.font_fallback = fallback
			if type == 2072:
				var recipe := MaterialRecipe.parse(fallback.get_string_from_ascii())
				result.fallback_material_texture = str(recipe.textures.get(0, "null"))
		return result
	var handle := FileAccess.open(path, FileAccess.READ)
	if handle == null or handle.get_length() <= 0 or handle.get_length() > MAX_ASSET_BYTES:
		result.error = "The file is empty, unavailable, or exceeds its size limit."
		return result
	var stamp := FileAccess.get_modified_time(path)
	var size := handle.get_length()
	var bytes := handle.get_buffer(size)
	handle.close()
	if bytes.size() != size or stamp != FileAccess.get_modified_time(path):
		result.error = "The file changed during the read."
		return result
	result.error = _validate(decoder, bytes, type)
	if result.error.is_empty():
		var digest := HashingContext.new()
		digest.start(HashingContext.HASH_SHA256)
		digest.update(bytes)
		result.entry = {"bytes":bytes, "identity":digest.finish().hex_encode()}
		if type == 2072:
			var recipe := MaterialRecipe.parse(bytes.get_string_from_ascii())
			result.entry.material_texture = str(recipe.textures.get(0,"null"))
	return result

static func _validate_raster_removals(output: Array[Dictionary], prior: Dictionary, baseline, decoder: Node) -> void:
	var removed: Dictionary = {}
	for row in output:
		if not row.get("removed_raster", false): continue
		if not removed.has(row.name): removed[row.name] = []
		removed[row.name].append(row)
	if removed.is_empty(): return

	var proposed := prior.duplicate()
	for row in output:
		if not row.error.is_empty() or row.type not in Rasters: continue
		if row.get("removed_raster", false): proposed.erase(row.key)
		elif not row.entry.is_empty(): proposed[row.key] = row.entry
	var candidate = baseline.development_candidate(proposed)
	for name: String in removed:
		var replacement: Dictionary = candidate.raster_location(name)
		var error := ""
		var fallback: Dictionary = {}
		if replacement.is_empty():
			error = "The file was deleted and no replacement is available."
		else:
			var type: int = replacement.type
			var bytes: PackedByteArray = candidate.get_resource(name, type)
			error = candidate.failure if not candidate.failure.is_empty() else _validate(decoder, bytes, type)
			if error.is_empty():
				var binding: Dictionary = candidate.location(name, type)
				if binding.get("layer", {}).get("kind") == "development":
					var canonical: String = candidate.resolve_resource_alias(name, type)
					fallback = {"key":canonical + ":" + str(type), "identity":binding.entry.identity}
		for row in removed[name]:
			row.error = error
			if not fallback.is_empty(): row.raster_fallback = fallback

static func _validate_material_inputs(output: Array[Dictionary], prior: Dictionary, baseline, decoder: Node) -> void:
	var pending_materials: Array[Dictionary] = []
	var proposed := prior.duplicate()
	for row in output:
		if not row.error.is_empty(): continue
		if row.entry.is_empty(): proposed.erase(row.key)
		else: proposed[row.key] = row.entry
		if row.type != 2072: continue
		var texture: String = row.entry.get("material_texture", row.get("fallback_material_texture", "null"))
		if texture != "null": pending_materials.append({"row":row, "texture":texture})
	if pending_materials.is_empty(): return
	var candidate = baseline.development_candidate(proposed)
	for material in pending_materials:
		var row: Dictionary = material.row
		var target: String = material.texture
		row.material_raster_target = target
		var location: Dictionary = candidate.raster_location(target)
		if location.is_empty():
			row.error = "Material texture " + target + " is unavailable."
			continue
		var type := int(location.type)
		var bytes: PackedByteArray = candidate.get_resource(target, type)
		var error: String = candidate.failure if not candidate.failure.is_empty() else _validate(decoder, bytes, type)
		if not error.is_empty():
			row.error = "Material texture " + target + " could not be prepared."
			continue
		row.material_raster = {
			"texture": target,
			"binding": _material_raster_binding(candidate, target, type),
		}

static func _material_raster_binding(source, name: String, type: int) -> Dictionary:
	if type == 0: return {}
	var binding: Dictionary = source.location(name, type)
	if binding.is_empty(): return {}
	var layer: Dictionary = binding.layer
	var entry: Dictionary = binding.entry
	return {
		"type": type,
		"name": source.resolve_resource_alias(name, type),
		"kind": layer.kind,
		"layer": layer.get("binding_identity", ""),
		"serial": layer.get("serial", -1),
		"entry": entry.identity if layer.kind == "development" else entry,
	}

static func _validate(decoder: Node, bytes: PackedByteArray, type: int) -> String:
	if bytes.is_empty(): return "The resource is empty."
	if type == 2072 or type == 2022:
		for byte in bytes:
			if byte < 32 and byte not in [9,10,13]: return "The material metadata contains invalid text."
		if type == 2072:
			var recipe := MaterialRecipe.parse(bytes.get_string_from_ascii())
			if recipe.textures.is_empty(): return "The material has no supported texture entry."
			return MaterialRecipe.unavailable(recipe)
		return ""
	var method := "mdl-original" if type == 2002 else "font-v1" if type == 2074 else "raster"
	var parsed: Dictionary = decoder.decode_uncached(bytes, type, method, "")
	return str(parsed.error)

func _publish(results: Array[Dictionary]) -> void:
	if catalog == null: return
	var accepted: Dictionary = {}
	var failed := PackedStringArray()
	# Admit available replacements before removing the previous raster. A
	# replacement may have been superseded or refused by the resident limit.
	var ordered: Array[Dictionary] = []
	var dependent_removals: Array[Dictionary] = []
	var dependent_materials: Array[Dictionary] = []
	for result in results:
		if result.has("raster_fallback"): dependent_removals.append(result)
		elif result.has("material_raster"): dependent_materials.append(result)
		else: ordered.append(result)
	ordered.append_array(dependent_removals)
	ordered.append_array(dependent_materials)
	var accepted_rasters: RefCounted
	for result in ordered:
		var filename := str(result.filename)
		var filename_key := filename.to_lower()
		if versions.get(filename_key) != result.version: continue
		versions.erase(filename_key)
		waiting_materials.erase(filename_key)
		if result.get("removed_raster", false):
			retained_raster_removals[filename_key] = filename
		if not result.error.is_empty():
			_wait_for_material_raster(result)
			failed.append(filename + "  " + str(result.error))
			continue
		if result.has("raster_fallback"):
			var fallback: Dictionary = result.raster_fallback
			if entries.get(fallback.key, {}).get("identity") != fallback.identity:
				failed.append(filename + "  The replacement raster could not be admitted.")
				continue
		if result.has("material_raster"):
			# Check the resource that will actually win after this batch.
			# A worker may have validated a raster that was superseded or refused.
			if accepted_rasters == null: accepted_rasters = catalog.development_candidate(entries)
			var proof: Dictionary = result.material_raster
			var raster: Dictionary = accepted_rasters.raster_location(proof.texture)
			var binding := _material_raster_binding(accepted_rasters, proof.texture, int(raster.get("type", 0)))
			if binding != proof.binding:
				_wait_for_material_raster(result)
				failed.append(filename + "  The validated material texture was superseded or could not be admitted.")
				continue
		var key := str(result.key)
		var previous: Dictionary = entries.get(key, {})
		var entry: Dictionary = result.entry
		if previous.get("identity","") == entry.get("identity",""):
			retained_raster_removals.erase(filename_key)
			continue
		if int(result.type) == 2074:
			# SFNT bounds checks do not guarantee the renderer can open a face.
			var candidate := FontFile.new()
			candidate.data = entry.bytes if not entry.is_empty() else result.font_fallback
			candidate.allow_system_fallback = false
			if candidate.get_height(16) <= 0.0:
				failed.append(filename + "  The replacement font cannot be opened.")
				continue
		var previous_bytes: int = previous.bytes.size() if previous.has("bytes") else 0
		var next_bytes: int = entry.bytes.size() if entry.has("bytes") else 0
		if resident_bytes - previous_bytes + next_bytes > MAX_RESIDENT_BYTES or (entries.size() >= MAX_FILES and previous.is_empty()):
			failed.append(filename + "  The development cache is full.")
			continue
		retained_raster_removals.erase(filename_key)
		resident_bytes += next_bytes - previous_bytes
		if entry.is_empty(): entries.erase(key)
		else: entries[key] = entry
		var previous_binding: Dictionary = catalog.location(result.name,result.type)
		accepted[key] = {"name":result.name, "type":result.type, "was_visible":previous_binding.get("layer",{}).get("kind")=="development"}
	if not accepted.is_empty():
		catalog.install_development_entries(entries)
		for change in accepted.values():
			if change.type in Rasters: _retry_material_raster(change.name, change.type)
			var active_binding: Dictionary = catalog.location(change.name,change.type)
			if change.was_visible or active_binding.get("layer",{}).get("kind")=="development":
				_refresh_dependencies(change.name, change.type)
	if not failed.is_empty():
		_report("Kept the last working assets. " + failed[0])
	elif not accepted.is_empty():
		_report("Accepted %d development asset change%s." % [accepted.size(), "" if accepted.size()==1 else "s"])

func _wait_for_material_raster(result: Dictionary) -> void:
	if not result.has("material_raster_target") or waiting_materials.size() >= MAX_FILES:
		return
	var filename: String = result.filename
	waiting_materials[filename.to_lower()] = {
		"filename": filename, "texture": result.material_raster_target,
	}

func _retry_material_raster(name: String, type: int) -> void:
	for key: String in waiting_materials:
		if pending.has(key): continue
		if pending.size() >= MAX_FILES: return
		var material: Dictionary = waiting_materials[key]
		if material.texture == name or catalog.resolve_resource_alias(material.texture, type) == name:
			_queue([material.filename])

func _refresh_dependencies(name: String, type: int) -> void:
	get_tree().call_group(FONT_OWNERS, "refresh_development_font", catalog, name, type)
	if type == 2074: return
	_queue_world_refresh(name, type)
	if type in Rasters:
		for key in entries:
			var texture: String = entries[key].get("material_texture", "")
			if not texture.is_empty() and catalog.resolve_resource_alias(texture, type) == name:
				_queue_world_refresh(str(key).trim_suffix(":2072"), 2072)

func _queue_world_refresh(name: String, type: int) -> void:
	if not queued_refresh.has(name): queued_refresh[name] = []
	if type not in queued_refresh[name]: queued_refresh[name].append(type)

func set_world(target_world: Node) -> void:
	if world == target_world: return
	# A new area may already have requested source data. Redeliver accepted
	# changes there with its own placements and cursor.
	if not presentation.is_empty():
		for name in presentation[1]:
			for type in presentation[1][name]: _queue_world_refresh(name, type)
	presentation.clear()
	presentation_cursor = 0
	world = target_world
	if _has_scene_work(): set_process(true)

func _has_live_world() -> bool:
	return is_instance_valid(world) and not world.closed and not world.retiring

func _has_scene_work() -> bool:
	return _has_live_world() and (not presentation.is_empty() or not queued_refresh.is_empty())

func _refresh_scene() -> void:
	if not _has_live_world():
		set_world(null)
		return
	if presentation.is_empty():
		if queued_refresh.is_empty(): return
		if is_instance_valid(world.terrain):
			for name in queued_refresh:
				var types: Array = queued_refresh[name]
				if 2002 in types and world.terrain.has_method("refresh_development_tile_model"):
					world.terrain.refresh_development_tile_model(name)
				if types.any(func(type): return type in [3, 2033, 2073, 2072, 2022]):
					world.terrain.refresh_server_texture(name, true)
		var effects: Variant = world.get("effects")
		if is_instance_valid(effects) and effects.has_method("refresh_development_models"):
			effects.refresh_development_models(queued_refresh)
		presentation = [world.instances.keys(), queued_refresh]
		queued_refresh = {}
		presentation_cursor = 0
	var ids: Array = presentation[0]
	var until := mini(ids.size(), presentation_cursor + REFRESH_BATCH)
	for index in range(presentation_cursor, until):
		world.refresh_development_instance(int(ids[index]), presentation[1])
	presentation_cursor = until
	if presentation_cursor >= ids.size():
		presentation.clear()

func _report(message: String) -> void:
	last_status = message
	status_changed.emit(message)

func await_scope_task() -> void:
	if task >= 0:
		WorkerThreadPool.wait_for_task_completion(task)
		task = -1

func stop_reading() -> void:
	await_scope_task()
	directory = ""
	pending.clear()
	versions.clear()
	retained_raster_removals.clear()
	waiting_materials.clear()
	scan_results.clear()
	set_process(_has_scene_work())

func restore_installed() -> void:
	_restore_installed_except({})

func _restore_installed_except(carried: Dictionary) -> void:
	stop_reading()
	if catalog == null or entries.is_empty(): return
	var preserved := {}
	for key: String in entries:
		if carried.has(key): preserved[key] = entries[key]
	if preserved.size() == entries.size(): return
	if not preserved.is_empty():
		# A shared material can carry over only with the raster that was
		# validated for it. The new watch will prepare the material again.
		var remaining = catalog.development_candidate(preserved)
		for key: String in preserved.keys():
			var texture: String = preserved[key].get("material_texture", "null")
			if texture == "null": continue
			var current: Dictionary = catalog.raster_location(texture)
			var next: Dictionary = remaining.raster_location(texture)
			if _material_raster_binding(catalog, texture, int(current.get("type", 0))) != \
				_material_raster_binding(remaining, texture, int(next.get("type", 0))):
				preserved.erase(key)
	var removed: Array[Dictionary] = []
	for key: String in entries.keys():
		if preserved.has(key): continue
		var name := key.get_slice(":", 0)
		var type := key.get_slice(":", 1).to_int()
		var layer: Dictionary = catalog.location(name, type).get("layer", {})
		if layer.get("kind") == "development":
			removed.append({"name":name, "type":type})
		resident_bytes -= entries[key].bytes.size()
		entries.erase(key)
	catalog.install_development_entries(entries)
	for row in removed: _refresh_dependencies(row.name, row.type)
	set_process(_has_scene_work())

func close() -> void:
	stop_reading()
	set_process(false)
	if catalog != null and not entries.is_empty():
		catalog.install_development_entries({})
	catalog = null
	world = null
	entries.clear()
	presentation.clear()
	presentation_cursor = 0
	queued_refresh.clear()
	resident_bytes = 0

func _exit_tree() -> void:
	close()
