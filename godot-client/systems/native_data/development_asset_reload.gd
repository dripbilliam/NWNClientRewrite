extends Node

signal status_changed(message: String)
signal alloy_models_reloaded(owner: Node)

const Assets = preload("res://systems/native_data/asset_service.gd")
const SafeLoose = preload("res://systems/native_data/loose_index.gd")
const MaterialRecipe = preload("res://systems/native_data/programmed_material_recipe.gd")
const EnhancedMaterialSource = preload("res://systems/native_data/enhanced_material_source.gd")
const TextureController = preload("res://systems/native_data/native_texture_controller.gd")
const Types = {"tga":3, "dds":2033, "ktx":2073, "mdl":2002, "wok":2016, "mtr":2072, "txi":2022, "ttf":2074}
# The CX model reload entry takes direct model keys and changed material names.
const MATERIAL := 2072
const ModelTypes = [2002, 2016, MATERIAL]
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
var alloy_output := false
var _alloy_edits: Dictionary = {}
var _alloy_alias_keys: Dictionary = {}
var directory := ""
var pending: Dictionary = {}
var versions: Dictionary = {}
var retained_raster_removals: Dictionary = {}
var waiting_materials: Dictionary = {}
var entries: Dictionary = {}
var scan_results: Array[Dictionary] = []
var sampler_preflight: Dictionary = {}
var revisions := 0
var task := -1
var resident_bytes := 0
var names := RegEx.new()
var presentation: Array = []
var presentation_cursor := 0
var queued_refresh: Dictionary = {}
var last_status := ""

func _init() -> void:
	names.compile("^[a-z0-9_-]{1,32}\\.(?:tga|dds|ktx|mdl|wok|mtr|txi|ttf)$")
	set_process(false)

func _allowed_file(filename: Variant) -> bool:
	return filename is String and names.search(filename.to_lower()) != null \
		and (alloy_output or not filename.to_lower().ends_with(".wok"))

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
			if _allowed_file(filename):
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
		if not _allowed_file(filename):
			continue
		var key: String = filename.to_lower()
		if not pending.has(key) and pending.size() >= MAX_FILES:
			_report("The development asset queue is full.")
			break
		var type := int(Types[key.get_extension()])
		if alloy_output and type in ModelTypes:
			_alloy_edits.erase(key.get_basename() + ":" + str(type))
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
	if task < 0:
		if not sampler_preflight.is_empty(): _continue_sampler_preflight()
		elif not pending.is_empty(): _prepare_next()
	_refresh_scene()
	if task < 0 and pending.is_empty() and sampler_preflight.is_empty() and not _has_scene_work():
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
	var requested := {}
	for request: Dictionary in requests:
		var type: int = Types[request.filename.get_extension().to_lower()]
		request.alloy_model = alloy_output and type in ModelTypes
		if type in Rasters or type == 2022:
			var alias: String = catalog.resolve_resource_alias(request.filename.get_basename().to_lower(), type)
			requested[alias] = type
	if requested.is_empty():
		_start_scan(requests)
		return
	var companions := {}
	for entry: Dictionary in entries.values():
		var inputs: Dictionary = entry.get("material_inputs", {})
		_check_companion_names(inputs.get("auxiliary", PackedStringArray()), requested, companions)
	var placements: Array = world.instances.values() if _has_live_world() else []
	if _has_live_world() and is_instance_valid(world.terrain): placements.append_array(world.terrain.instances.values())
	sampler_preflight = {"requests":requests,"requested":requested,"companions":companions,"placements":placements,"cursor":0}
	_continue_sampler_preflight()

func _continue_sampler_preflight() -> void:
	var state := sampler_preflight
	var requested: Dictionary = state.requested
	var companions: Dictionary = state.companions
	var placements: Array = state.placements
	var until := mini(state.cursor + REFRESH_BATCH, placements.size())
	while companions.size() < requested.size() and state.cursor < until:
		var instance: Variant = placements[state.cursor]
		state.cursor += 1
		if not is_instance_valid(instance) or instance.is_queued_for_deletion(): continue
		var meshes: Variant = instance.get("meshes")
		if not meshes is Array: continue
		for mesh in meshes:
			if not is_instance_valid(mesh): continue
			var facts: Dictionary = mesh.get_meta("native_mesh_source", {})
			var sources: Dictionary = facts.get("enhanced_material_sources", {})
			_check_companion_names(sources.get("rasters", PackedStringArray()), requested, companions)
	if companions.size() != requested.size() and state.cursor < placements.size(): return
	var requests: Array[Dictionary] = state.requests
	for request: Dictionary in requests:
		var type: int = Types[request.filename.get_extension().to_lower()]
		request.enhanced_companion = type in Rasters or type == 2022
		if request.enhanced_companion:
			request.enhanced_companion = companions.has(catalog.resolve_resource_alias(request.filename.get_basename().to_lower(), type))
	sampler_preflight = {}
	_start_scan(requests)

func _check_companion_names(names: PackedStringArray, requested: Dictionary, found: Dictionary) -> void:
	for name: String in names:
		for selected: String in requested:
			if not found.has(selected) and selected == catalog.resolve_resource_alias(name, int(requested[selected])):
				found[selected] = true

func _start_scan(requests: Array[Dictionary]) -> void:
	var selected := directory
	var prior := entries.duplicate()
	var baseline = catalog.development_candidate({})
	task = WorkerThreadPool.add_task(func() -> void:
		var output: Array[Dictionary] = []
		var decoder: Node = Assets.new() if requests.any(func(row): return not row.alloy_model) else null
		for row in requests:
			output.append(_prepare_file(selected, row, prior, baseline, decoder))
		_validate_raster_removals(output, prior, baseline, decoder)
		_validate_material_inputs(output, prior, baseline, decoder)
		if decoder != null: decoder.free()
		scan_results = output, false, "Development asset validation")

static func _prepare_file(base: String, row: Dictionary, prior: Dictionary, baseline, decoder: Node) -> Dictionary:
	var filename: String = row.filename
	var name := filename.get_basename().to_lower()
	var type := int(Types[filename.get_extension().to_lower()])
	var alloy_model: bool = row.get("alloy_model", false)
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
		if alloy_model:
			# The selected installed bytes will be probed by CX after removal.
			var sources: Array[String] = baseline.resource_alias_sources(name, type)
			if type != MATERIAL and not sources.is_empty() and not baseline.has_resource(sources[0], type):
				result.error = "The file was deleted and no replacement is available."
			return result
		if not baseline.has_resource(name, type):
			result.error = "The file was deleted and no replacement is available."
			return result
		var fallback: PackedByteArray = baseline.get_resource(name, type)
		result.error = baseline.failure if not baseline.failure.is_empty() else _validate(decoder, fallback, type)
		if result.error.is_empty():
			if type == 2074: result.font_fallback = fallback
			if type == 2072: result.fallback_material_inputs = _material_inputs(fallback)
			if type == 2022 and row.get("enhanced_companion", false): result.error = _companion_txi_error(fallback)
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
	if not alloy_model:
		result.error = _validate_companion(decoder, bytes, type) if row.get("enhanced_companion", false) else _validate(decoder, bytes, type)
	if result.error.is_empty():
		var digest := HashingContext.new()
		digest.start(HashingContext.HASH_SHA256)
		digest.update(bytes)
		result.entry = {"bytes":bytes, "identity":digest.finish().hex_encode()}
		if type == MATERIAL and not alloy_model: result.entry.material_inputs = _material_inputs(bytes)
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
		if row.type == MATERIAL and (row.entry.has("material_inputs") or row.has("fallback_material_inputs")):
			pending_materials.append(row)
	if pending_materials.is_empty(): return
	var candidate = baseline.development_candidate(proposed)
	var checked: Dictionary = {}
	for row in pending_materials:
		var inputs: Dictionary = row.entry.get("material_inputs", row.get("fallback_material_inputs", {}))
		var required: PackedStringArray = inputs.get("rasters", PackedStringArray())
		if required.is_empty(): continue
		row.material_raster_targets = required
		var proof: Dictionary = {}
		for name in required:
			var target: String = name
			var companion: bool = target in inputs.get("auxiliary", PackedStringArray())
			var key := [target, companion]
			if not checked.has(key): checked[key] = _validate_material_raster(candidate, decoder, target, companion)
			var prepared: Dictionary = checked[key]
			if prepared.has("error"):
				row.error = prepared.error
				break
			proof[target] = prepared
		if row.error.is_empty(): row.material_rasters = proof

static func _validate_material_raster(candidate, decoder: Node, name: String, companion: bool) -> Dictionary:
	var location: Dictionary = candidate.raster_location(name)
	if location.is_empty(): return {"error":"Material texture " + name + " is unavailable."}
	var type: int = location.type
	var bytes: PackedByteArray = candidate.get_resource(name, type)
	var error: String = candidate.failure if not candidate.failure.is_empty() else (_validate_companion(decoder, bytes, type) if companion else _validate(decoder, bytes, type))
	if not error.is_empty(): return {"error":"Material texture " + name + " could not be prepared."}
	var profile := {"raster":_material_raster_binding(candidate, name, type)}
	if companion:
		profile.txi = _material_raster_binding(candidate, name, 2022)
		if not profile.txi.is_empty():
			var metadata: PackedByteArray = candidate.get_resource(name, 2022)
			if not candidate.failure.is_empty() or not _companion_txi_error(metadata).is_empty():
				return {"error":"Material texture " + name + " requires an unsupported sampler."}
	return profile

static func _material_inputs(bytes: PackedByteArray) -> Dictionary:
	var detail := EnhancedMaterialSource.parse(bytes, true)
	if detail.is_empty():
		var recipe := MaterialRecipe.parse(bytes.get_string_from_ascii())
		if recipe.textures.is_empty() or not MaterialRecipe.unavailable(recipe).is_empty() or _has_orm_declaration(bytes): return {}
		var primary: String = str(recipe.textures.get(0,"null"))
		return {"rasters":PackedStringArray([primary]) if primary != "null" else PackedStringArray()}
	var names := PackedStringArray()
	var bitmap: String = detail.get("bitmap", "")
	if not bitmap.is_empty(): names.append(bitmap)
	var auxiliary := PackedStringArray()
	for name: String in detail.maps.values():
		if not auxiliary.has(name): auxiliary.append(name)
		if not names.has(name): names.append(name)
	return {"rasters":names,"auxiliary":auxiliary,"enhanced":true}

static func _has_orm_declaration(bytes: PackedByteArray) -> bool:
	var active := false
	for row in bytes.get_string_from_ascii().split("\n"):
		var trimmed := row.get_slice("#", 0).get_slice("//", 0).strip_edges().to_lower().replace("\t", " ")
		var words := trimmed.split(" ", false)
		if not words.is_empty() and words[0] == "texture11":
			active = words.size() < 2 or words[1] != "null"
	return active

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

static func _companion_txi_error(bytes: PackedByteArray) -> String:
	var attributes := TextureController.parse_txi(bytes)
	return "An authored material map requires a static two-dimensional texture." if attributes.cube or not attributes.controller.is_empty() else ""

static func _validate_companion(decoder: Node, bytes: PackedByteArray, type: int) -> String:
	if type == 2022:
		var validation := _validate(decoder, bytes, type)
		return _companion_txi_error(bytes) if validation.is_empty() else validation
	var decoded: Dictionary = decoder.decode_uncached(bytes, type, "raster", "")
	if not str(decoded.error).is_empty(): return str(decoded.error)
	return "" if decoded.value.get("format", "") in EnhancedMaterialSource.RASTER_FORMATS else "The authored map's texture format is unsupported."

static func _validate(decoder: Node, bytes: PackedByteArray, type: int) -> String:
	if bytes.is_empty(): return "The resource is empty."
	if type == 2072 or type == 2022:
		for byte in bytes:
			if byte < 32 and byte not in [9,10,13]: return "The material metadata contains invalid text."
		if type == 2072:
			if not _material_inputs(bytes).is_empty(): return ""
			return "The material has no valid supported recipe or authored material channels."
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
		elif result.has("material_rasters"): dependent_materials.append(result)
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
		if result.has("material_rasters"):
			# A worker may have validated a sampler superseded by a newer edit.
			if accepted_rasters == null: accepted_rasters = catalog.development_candidate(entries)
			var current := true
			for name: String in result.material_rasters:
				var proof: Dictionary = result.material_rasters[name]
				var raster: Dictionary = accepted_rasters.raster_location(name)
				if _material_raster_binding(accepted_rasters, name, int(raster.get("type", 0))) != proof.raster \
						or (proof.has("txi") and _material_raster_binding(accepted_rasters, name, 2022) != proof.txi):
					current = false
					break
			if not current:
				_wait_for_material_raster(result)
				failed.append(filename + "  A validated material texture was superseded or could not be admitted.")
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
		if not _can_admit(key, previous_bytes, next_bytes):
			failed.append(filename + "  The development cache is full.")
			continue
		retained_raster_removals.erase(filename_key)
		if alloy_output and result.type in ModelTypes:
			# A pending edit must never become the source for initial placement.
			_alloy_edits[key] = {"name":result.name, "type":result.type, "entry":entry}
			continue
		resident_bytes += next_bytes - previous_bytes
		if entry.is_empty(): entries.erase(key)
		else: entries[key] = entry
		var previous_binding: Dictionary = catalog.location(result.name,result.type)
		accepted[key] = {"name":result.name, "type":result.type, "was_visible":previous_binding.get("layer",{}).get("kind")=="development"}
	if not accepted.is_empty():
		catalog.install_development_entries(entries)
		for change in accepted.values():
			if alloy_output and change.type in ModelTypes: continue
			if change.type in Rasters or change.type == 2022: _retry_material_raster(change.name, change.type)
			var active_binding: Dictionary = catalog.location(change.name,change.type)
			if change.was_visible or active_binding.get("layer",{}).get("kind")=="development":
				_refresh_dependencies(change.name, change.type)
	if not failed.is_empty():
		_report("Kept the last working assets. " + failed[0])
	elif not _alloy_edits.is_empty():
		_report("Queued development model changes for Alloy.")
	elif not accepted.is_empty():
		_report("Accepted %d development asset change%s." % [accepted.size(), "" if accepted.size()==1 else "s"])

func _wait_for_material_raster(result: Dictionary) -> void:
	if not result.has("material_raster_targets") or waiting_materials.size() >= MAX_FILES:
		return
	var filename: String = result.filename
	waiting_materials[filename.to_lower()] = {"filename":filename, "textures":result.material_raster_targets}

func _retry_material_raster(name: String, type: int) -> void:
	for key: String in waiting_materials:
		if pending.has(key): continue
		if pending.size() >= MAX_FILES: return
		var material: Dictionary = waiting_materials[key]
		for texture: String in material.textures:
			if texture == name or catalog.resolve_resource_alias(texture, type) == name:
				_queue([material.filename])
				break

func _refresh_dependencies(name: String, type: int) -> void:
	get_tree().call_group(FONT_OWNERS, "refresh_development_font", catalog, name, type)
	if type == 2074: return
	_queue_world_refresh(name, type)
	if type in Rasters:
		for key in entries:
			var inputs: Dictionary = entries[key].get("material_inputs", {})
			if inputs.get("enhanced", false): continue # Mesh owners track these separately.
			for texture: String in inputs.get("rasters", PackedStringArray()):
				if catalog.resolve_resource_alias(texture, type) == name:
					_queue_world_refresh(str(key).trim_suffix(":2072"), 2072)

func _queue_world_refresh(name: String, type: int) -> void:
	if not queued_refresh.has(name): queued_refresh[name] = []
	if type not in queued_refresh[name]: queued_refresh[name].append(type)

func _can_admit(key: String, old_size: int, new_size: int) -> bool:
	var occupied := resident_bytes - old_size + new_size
	var count := entries.size() + int(not entries.has(key))
	# Reserve only growth. A proposed deletion or shrink cannot free space
	# for other edits before the active native owner accepts it.
	for staged: String in _alloy_edits:
		if staged == key: continue
		var proposed: Dictionary = _alloy_edits[staged].entry
		if proposed.is_empty(): continue
		var current: Dictionary = entries.get(staged, {})
		if current.is_empty(): count += 1
		occupied += maxi(0, proposed.bytes.size() - (0 if current.is_empty() else current.bytes.size()))
	return occupied <= MAX_RESIDENT_BYTES and (count <= MAX_FILES or new_size == 0)

static func _model_key(name: String, type: int) -> String:
	return name + ".wok" if type == 2016 else name

func reload_alloy_alias(source, target_world: Node, name: String, type: int, shared_texture := false) -> void:
	if not alloy_output or type not in ModelTypes: return
	if catalog != source:
		close()
		catalog = source
	set_world(target_world)
	if not _has_live_world(): return
	var key := name + ":" + str(type)
	_alloy_alias_keys[key] = {"name":name, "type":type,
			"texture":shared_texture or _alloy_alias_keys.get(key, {}).get("texture", false)}
	set_process(true)

func _reload_models(keys: Array[String], materials: Array[String] = [], textures: Array[String] = []) -> String:
	if not ClassDB.class_has_method(&"NwnAlloy", &"reload_models"):
		return "Missing Alloy model reload binding."
	var result: String = ClassDB.class_call_static(&"NwnAlloy", &"reload_models", world.generation, keys, materials, textures)
	if result.is_empty() or result.begins_with("applied_with_error "):
		alloy_models_reloaded.emit(world)
	return result

func _refresh_alloy_models() -> void:
	if not is_instance_valid(world.terrain) or not world.terrain.alloy_tiles_ready: return
	var failure := ""
	var accepted := 0
	# Expose one proposed file to the live source only during its synchronous
	# CX probe. No unverified bytes escape to initial tile or gameplay loads.
	for key: String in _alloy_edits.keys():
		var edit: Dictionary = _alloy_edits[key]
		var sources: Array[String] = catalog.resource_alias_sources(edit.name, edit.type)
		var was_visible: bool = not sources.is_empty() and \
			catalog.location(sources[0], edit.type).get("layer", {}).get("kind") == "development"
		var proposed := entries.duplicate()
		if edit.entry.is_empty(): proposed.erase(key)
		else: proposed[key] = edit.entry
		catalog.install_development_entries(proposed)
		var keys: Array[String] = []
		if not sources.is_empty() and (was_visible or \
				catalog.location(sources[0], edit.type).get("layer", {}).get("kind") == "development"):
			for name in sources: keys.append(_model_key(name, edit.type))
		var error := ""
		if not keys.is_empty():
			if edit.type == MATERIAL:
				var textures: Array[String] = []
				for name in keys:
					if _alloy_alias_keys.get(name + ":" + str(MATERIAL), {}).get("texture", false): textures.append(name)
				error = _reload_models([], keys, textures)
			else: error = _reload_models(keys)
		# CX may have replaced the live root before a child failed to load.
		# Keep the catalog consistent with the published root in that case.
		var applied := error.begins_with("applied_with_error ")
		if not error.is_empty() and not applied: catalog.install_development_entries(entries)
		if error == "area_pending": break
		_alloy_edits.erase(key)
		if error.is_empty() or applied:
			if entries.has(key): resident_bytes -= entries[key].bytes.size()
			if not edit.entry.is_empty(): resident_bytes += edit.entry.bytes.size()
			entries = proposed
			if not keys.is_empty():
				for name in sources: _alloy_alias_keys.erase(name + ":" + str(edit.type))
			if applied:
				failure = "Alloy applied %s with errors. " % key + error.trim_prefix("applied_with_error ")
			else:
				accepted += 1
			continue
		if failure.is_empty(): failure = "Alloy reload failed. Restored the previous catalog entry for " + key + ". " + error
	if _alloy_edits.is_empty() and not _alloy_alias_keys.is_empty():
		var keys: Array[String] = []
		var materials: Array[String] = []
		var textures: Array[String] = []
		for change: Dictionary in _alloy_alias_keys.values():
			if change.type == MATERIAL: materials.append(change.name)
			else: keys.append(_model_key(change.name, change.type))
			if change.texture: textures.append(change.name)
		var error := _reload_models(keys, materials, textures)
		if error != "area_pending":
			_alloy_alias_keys.clear()
			if not error.is_empty():
				failure = "Alloy server model override applied with errors. " + error.trim_prefix("applied_with_error ") \
						if error.begins_with("applied_with_error ") else "Alloy server model override failed. " + error
				push_error(failure)
	if not failure.is_empty(): _report(failure)
	elif accepted > 0: _report("Accepted %d Alloy development asset change(s)." % accepted)

func set_world(target_world: Node) -> void:
	if world == target_world: return
	# Server aliases are already installed for a new area. A pending reload
	# of the previous area's existing instances must not cross generations.
	_alloy_alias_keys.clear()
	# If the owner retired between disabling a watch and its next process,
	# restore the committed catalog before a new owner can place any tiles.
	var restored := false
	for key: String in _alloy_edits.keys():
		if not _alloy_edits[key].get("restore", false): continue
		_alloy_edits.erase(key)
		resident_bytes -= entries[key].bytes.size()
		entries.erase(key)
		restored = true
	if restored: catalog.install_development_entries(entries)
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
	return _has_live_world() and (not presentation.is_empty() or not queued_refresh.is_empty() \
		or not _alloy_edits.is_empty() or not _alloy_alias_keys.is_empty())

func _refresh_scene() -> void:
	if not _has_live_world():
		set_world(null)
		return
	if alloy_output and (not _alloy_edits.is_empty() or not _alloy_alias_keys.is_empty()):
		_refresh_alloy_models()
	if presentation.is_empty():
		if queued_refresh.is_empty(): return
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
	_alloy_edits.clear()
	versions.clear()
	retained_raster_removals.clear()
	sampler_preflight.clear()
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
			var inputs: Dictionary = preserved[key].get("material_inputs", {})
			for texture: String in inputs.get("rasters", PackedStringArray()):
				var current: Dictionary = catalog.raster_location(texture)
				var next: Dictionary = remaining.raster_location(texture)
				var raster_changed := _material_raster_binding(catalog, texture, int(current.get("type", 0))) != \
					_material_raster_binding(remaining, texture, int(next.get("type", 0)))
				var txi_changed: bool = texture in inputs.get("auxiliary", PackedStringArray()) and \
					_material_raster_binding(catalog, texture, 2022) != _material_raster_binding(remaining, texture, 2022)
				if raster_changed or txi_changed:
					preserved.erase(key)
					break
	var removed: Array[Dictionary] = []
	for key: String in entries.keys():
		if preserved.has(key): continue
		var name := key.get_slice(":", 0)
		var type := key.get_slice(":", 1).to_int()
		var layer: Dictionary = catalog.location(name, type).get("layer", {})
		if alloy_output and type in ModelTypes:
			if _has_live_world():
				_alloy_edits[key] = {"name":name, "type":type, "entry":{}, "restore":true}
				continue
		elif layer.get("kind") == "development":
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
	_alloy_alias_keys.clear()
	entries.clear()
	presentation.clear()
	presentation_cursor = 0
	queued_refresh.clear()
	resident_bytes = 0

func _exit_tree() -> void:
	close()
