extends RefCounted
# One session's ordered resource catalog. Workers use independent file handles.
# No eager BIF/HAK payload reads, Three scene, GLB, JSON/base64 or Electron.
const TextureLocations = preload("res://systems/native_data/texture_locations.gd")
const Archive = preload("res://systems/native_data/archive_index.gd")
const PreparationStore=preload("res://systems/native_data/preparation_store.gd")
const NWSync=preload("res://systems/native_data/nwsync_store.gd")
const Loose=preload("res://systems/native_data/loose_index.gd")
const Residency=preload("res://systems/native_data/resource_residency.gd")
const LookupLog=preload("res://systems/native_data/resource_lookup_log.gd")
const ItemIconSources=preload("res://systems/native_data/item_icon_sources.gd")
const SpellbookIconSources=preload("res://systems/native_data/spellbook_icon_sources.gd")
const RASTER_STORAGE_ORDER: Array[int] = [2, 5, 3, 1]
const RASTER_FORMAT_ORDER: Array[int] = [2073, 2033, 2059, 3]
const VISUAL_ALIAS_TYPE := 2001
const VISUAL_ALIAS_TYPES := [3,2033,2073,6,1,2072,2022]
class BifStore:
	extends RefCounted
	var entries: Dictionary = {}
	var mutex := Mutex.new()
	var builds := 0
var failure := ""
var layers: Array = []
var recording
var ambient_audio_catalog: RefCounted
var resolved: Dictionary={}
var resolved_ready:=false
var resource_alias_revision := 0
var _mount_revision := 1
var _resource_aliases: Dictionary = {}
var _resource_alias_identity := ""
const DEVELOPMENT_PRIORITY := 22500000
var _development_entries: Dictionary = {}
var _development_identity := ""
var prepared_store:=PreparationStore.new()
var source_store: PreparationStore
var decoder_store=Residency.decoded
func _init(create_source_store: bool=true) -> void:
	if create_source_store: source_store=Residency.make_source_store()
	prepared_store.maximum_bytes=Residency.prepared_budget(); prepared_store.maximum_entries=2048
var bif_store := BifStore.new()
var bifs: Dictionary = bif_store.entries # Read-only view outside get_resource.
var stats := {"index_bytes":0,"payload_bytes":0,"reads":0,"lookup_us":0,"lookups":0,"loose_read_us":0,"archive_read_us":0,"bif_index_wait_us":0,"nwsync_read_us":0,"nwsync_wait_us":0,"nwsync_pipe_us":0,"nwsync_decode_us":0,"nwsync_manifest_bytes":0,"nwsync_manifest_generation_hits":0,"source_memory_hits":0,"source_coalesced_wait_us":0,"source_requests":0}
func count_source_cache(timing: Dictionary) -> void:
	for name in ["cache_read_us","cache_save_us","cache_prune_us","raw_cache_us"]:
		var key: String="nwsync_"+str(name); stats[key]=int(stats.get(key,0))+int(timing.get(name,0))
func residency_stats() -> Dictionary: return Residency.snapshot()
func debug_mounted_sources() -> Array[Dictionary]:
	var sources: Array[Dictionary] = []
	for layer in layers:
		sources.append({
			"name": layer.source_name,
			"priority": layer.priority,
			"entries": layer.entries.size(),
		})
	return sources

func invalidate() -> void:
	_mount_revision += 1
	# Detach bindings instead of mutating an index retained by existing forks.
	resolved={}; resolved_ready=false; source_store=Residency.make_source_store(); prepared_store.clear()
func build_resource_index() -> Dictionary:
	var began:=Time.get_ticks_usec(); var identities: Array=[]
	for layer in layers:
		if str(layer.get("binding_identity","")).is_empty(): identities.clear(); break
		identities.append(str(layer.binding_identity))
	if identities.size()==layers.size():
		var cached:=Residency.index("ordered-bindings",identities,[],func():return {"value":{"entries":compile_bindings()},"error":""},Residency.bindings)
		resolved=cached.value.entries; resolved_ready=true
		return {"resolved_entries":resolved.size(),"index_build_ms":(Time.get_ticks_usec()-began)/1000.0,"residency_hit":cached.cache_hit}
	resolved=compile_bindings(); resolved_ready=true
	return {"resolved_entries":resolved.size(),"index_build_ms":(Time.get_ticks_usec()-began)/1000.0,"residency_hit":false}
func compile_bindings() -> Dictionary:
	var entries: Dictionary={}
	for index in layers.size():
		for key in layers[index].entries:
			if not entries.has(key): entries[key]=index
	return entries
func development_candidate(entries: Dictionary) -> RefCounted:
	var copy := fork()
	copy._set_development_entries(entries)
	return copy

func install_development_entries(entries: Dictionary) -> void:
	_set_development_entries(entries)

func _set_development_entries(entries: Dictionary) -> void:
	var identities: Array = entries.keys()
	identities.sort()
	var signature: Array = []
	for key in identities:
		signature.append([key, entries[key].identity])
	var identity := JSON.stringify(signature).sha256_text() if not signature.is_empty() else ""
	if identity == _development_identity: return
	_development_entries = entries.duplicate()
	_development_entries.make_read_only()
	_development_identity = identity
	resource_alias_revision += 1
	source_store = Residency.make_source_store()
	prepared_store = PreparationStore.new()
	prepared_store.maximum_bytes = Residency.prepared_budget()
	prepared_store.maximum_entries = 2048

func reset() -> void:
	_mount_revision += 1
	_development_entries = {}
	_development_identity = ""
	clear_resource_aliases()
	ambient_audio_catalog=null
	prepared_store=PreparationStore.new()
	decoder_store=Residency.decoded; _init()
	layers=[]; resolved={}; resolved_ready=false; bif_store = BifStore.new(); bifs = bif_store.entries; failure = ""
	for key in stats: stats[key]=0
func mount_install(install_root: String, language: String = "en") -> bool:
	failure = ""
	if not language.is_valid_identifier(): failure = "Invalid install language directory"; return false
	var before: Array = layers.duplicate()
	# Localized KEY entries name their BIFs relative to the language root.
	var localized_root := install_root.path_join("lang").path_join(language)
	var sources := [[install_root, "nwn_base.key", 1000000, true],
		[install_root, "nwn_retail.key", 2000000, false], [localized_root, "nwn_base_loc.key", 3000000, false]]
	for source in sources:
		var path: String = source[0].path_join("data").path_join(source[1])
		if not FileAccess.file_exists(path) and not source[3]: continue
		if not mount_key(path, source[0], source[2]): layers = before; return false
	return true
func fork() -> RefCounted:
	# Immutable indexes are shared after locked publication. Every payload read
	# still opens its own file handle; workers never share a seek position.
	var copy = get_script().new(false)
	copy.layers = layers.duplicate()
	copy._mount_revision = _mount_revision
	copy.resolved=resolved; copy.resolved_ready=resolved_ready
	if not _resource_aliases.is_empty():
		# Workers keep the descriptor current when their request was admitted.
		# The next server event copies this map once before mutating it.
		_resource_aliases.make_read_only()
		copy._resource_aliases = _resource_aliases
		copy._resource_alias_identity = _resource_alias_identity
	copy.resource_alias_revision = resource_alias_revision
	copy._development_entries=_development_entries
	copy._development_identity=_development_identity
	copy.resource_alias_revision=resource_alias_revision
	copy.prepared_store=prepared_store
	copy.source_store=source_store
	copy.decoder_store=decoder_store
	copy.recording=recording
	copy.bif_store = bif_store; copy.bifs = bif_store.entries
	return copy
func mount_ambient_audio(directories: Array[String],profile_sources: int=0) -> void:
	# Loose ambient WAV is a fallback for the stock streaming lookup. Give
	# this view its own caches so a loose hit cannot enter normal WAV lookup.
	var copy = fork()
	copy.prepared_store = PreparationStore.new()
	for index in directories.size(): copy.mount_directory(directories[index],980000-index,[4],"",index<profile_sources)
	ambient_audio_catalog = copy if copy.layers.size() != layers.size() else null
func preparation_cache(): return prepared_store
func decoded_cache(): return decoder_store
func bif_index_build_count() -> int:
	bif_store.mutex.lock(); var count := bif_store.builds; bif_store.mutex.unlock(); return count
func mount_nwsync(manifest_hash: String, cache_directory: String, native_directory: String="", helper: String="", priority: int=40000000, raw_cache_directory: String="", store_directory: String="") -> bool:
	failure=""
	var store:=NWSync.new()
	if not store.configure(cache_directory,native_directory,helper,raw_cache_directory): failure="Native NWSync store is unavailable"; return false
	var manifest:=store.manifest(manifest_hash)
	if manifest.has("error"): failure=manifest.error; store.close(); return false
	stats.nwsync_manifest_bytes+=int(manifest.get("installed_manifest_export_bytes",0))
	stats.nwsync_manifest_generation_hits+=int(manifest.get("installed_manifest_generation_hit",false))
	layers.append({"kind":"nwsync","priority":priority,"serial":layers.size(),"storage_class":5,"store":store,"entries":manifest.entries,"binding_identity":"nwsync:"+str(manifest.identity),"source_name":manifest_hash,
		"store_directory":native_directory if store_directory.is_empty() else store_directory})
	invalidate()
	layers.sort_custom(func(a,b): return a.priority>b.priority or (a.priority==b.priority and a.serial<b.serial))
	return true
func mount_directory(directory: String, priority: int=10000000, types: Array=[],portrait_alias: String="",profile_safe: bool=false) -> bool:
	failure=""
	var reader:=Loose.new(); var index:=reader.scan(directory,types,profile_safe)
	if not reader.failure.is_empty(): failure=reader.failure; return false
	# The settings frame shares a TGA with other native windows. Omit only
	# its loose override when stock artwork is selected. Preserve the shared directory index
	# and give this selection its own ordered binding cache identity.
	var entries: Dictionary = index.entries
	var identity: String = reader.index_identity
	if OS.get_environment("NWNANALOG_ALLOY_STOCK_WINDOW_BACKGROUND") == "1" and entries.has("nui_windowh:3"):
		entries = entries.duplicate()
		entries.erase("nui_windowh:3")
		identity += "|without-nui_windowh:3"
	if entries.is_empty(): return true
	layers.append({"kind":"loose","priority":priority,"serial":layers.size(),"storage_class":2,"entries":entries,"binding_identity":identity,"portrait_alias":portrait_alias,"source_name":directory.replace("\\","/").rstrip("/").get_file()})
	invalidate()
	layers.sort_custom(func(a,b):return a.priority>b.priority or (a.priority==b.priority and a.serial<b.serial))
	return true
func mount_erf(path: String, priority: int = 0) -> bool:
	failure = ""
	var reader := Archive.new(); var index: Dictionary = reader.erf(path)
	if not reader.failure.is_empty(): failure = reader.failure; return false
	stats.index_bytes += reader.index_bytes
	layers.append({"kind": "erf", "priority": priority, "serial": layers.size(), "archive": index, "entries": index.entries,"binding_identity":reader.index_identity,"source_name":path.get_file()})
	invalidate()
	layers.sort_custom(func(a, b): return a.priority > b.priority or (a.priority == b.priority and a.serial < b.serial))
	return true
func mount_key(path: String, install_root: String, priority: int = 0) -> bool:
	failure = ""
	var reader := Archive.new(); var index: Dictionary = reader.key(path)
	if not reader.failure.is_empty(): failure = reader.failure; return false
	stats.index_bytes += reader.index_bytes
	layers.append({"kind": "key", "priority": priority, "serial": layers.size(), "root": install_root.simplify_path(), "entries": index.entries,"binding_identity":reader.index_identity,"source_name":path.get_file()})
	invalidate()
	layers.sort_custom(func(a, b): return a.priority > b.priority or (a.priority == b.priority and a.serial < b.serial))
	return true
func _valid_alias_resref(value: String) -> bool:
	return not value.is_empty() and value.to_utf8_buffer().size() <= 16

func _alias_changed() -> void:
	_resource_alias_identity = ""
	resource_alias_revision += 1

func apply_resource_alias(action: String, type: int, source: String, replacement: String = "") -> bool:
	if action not in ["S","C"] or type < 0 or type > 65535 or not _valid_alias_resref(source): return false
	if action == "S" and not _valid_alias_resref(replacement): return false
	var object_types: Array = VISUAL_ALIAS_TYPES if type == VISUAL_ALIAS_TYPE else [type]
	var name := source.to_lower()
	var value := replacement.to_lower() if action == "S" else ""
	var changed := false
	for object_type in object_types:
		var key := name + ":" + str(object_type)
		if _resource_aliases.get(key,"") == value: continue
		if not changed and _resource_aliases.is_read_only(): _resource_aliases = _resource_aliases.duplicate()
		if action == "S": _resource_aliases[key] = value
		else: _resource_aliases.erase(key)
		changed = true
	if changed: _alias_changed()
	return true

func clear_resource_aliases() -> void:
	if _resource_aliases.is_empty(): return
	_resource_aliases = {}
	_alias_changed()

func resource_alias_identity() -> String:
	if _resource_alias_identity.is_empty() and not _resource_aliases.is_empty():
		_resource_alias_identity = JSON.stringify(_resource_aliases).sha256_text()
	return _resource_alias_identity if _development_identity.is_empty() else _resource_alias_identity+":"+_development_identity

func resolve_resource_alias(name: String, type: int) -> String:
	return _resolve_normalized_alias(name.to_lower(),type)

# A changed file can be requested under several logical resrefs. Follow the
# same single typed override as location(), including when the file's own
# name is redirected elsewhere.
func resource_alias_sources(physical_name: String, type: int) -> Array[String]:
	var physical := physical_name.to_lower()
	var sources: Array[String] = []
	if resolve_resource_alias(physical, type) == physical: sources.append(physical)
	var suffix := ":" + str(type)
	for key: String in _resource_aliases:
		if _resource_aliases[key] != physical or not key.ends_with(suffix): continue
		var source := key.trim_suffix(suffix)
		if source != physical: sources.append(source)
	return sources

func _resolve_normalized_alias(name: String, type: int) -> String:
	# GetKeyEntry calls GetOverride once and searches its returned name.
	return name if _resource_aliases.is_empty() else _resource_aliases.get(name + ":" + str(type),name)

func location(name: String, type: int) -> Dictionary:
	return _binding(resolve_resource_alias(name,type),type)

func _binding(name: String, type: int) -> Dictionary:
	var began:=Time.get_ticks_usec(); stats.lookups+=1
	var key := name + ":" + str(type)
	if _development_entries.has(key):
		if resolved_ready:
			var installed_index := int(resolved.get(key,-1))
			if installed_index < 0 or int(layers[installed_index].priority) < DEVELOPMENT_PRIORITY:
				return _development_binding(key)
		else:
			var installed_wins := false
			for layer in layers:
				if int(layer.priority) < DEVELOPMENT_PRIORITY: break
				if layer.entries.has(key):
					installed_wins = true
					break
			if not installed_wins: return _development_binding(key)
	if resolved_ready:
		var index:=int(resolved.get(key,-1)); stats.lookup_us+=Time.get_ticks_usec()-began
		if index<0: return {}
		var layer: Dictionary=layers[index]
		return {"layer":layer,"entry":layer.entries[key]}
	for layer in layers:
		if layer.entries.has(key):
			stats.lookup_us+=Time.get_ticks_usec()-began
			return {"layer": layer, "entry": layer.entries[key]}
	stats.lookup_us+=Time.get_ticks_usec()-began
	return {}
func _development_binding(key: String) -> Dictionary:
	return {"layer":{"kind":"development","priority":DEVELOPMENT_PRIORITY,"storage_class":2},
		"entry":_development_entries[key]}

func has_resource(name: String, type: int) -> bool: return not location(name, type).is_empty()

# A positive value identifies the immutable bindings used by the next fork.
# Reject in-flight reads when a mount, alias or development override changes.
func resource_stamp(name: String, type: int) -> int:
	return _mount_revision + resource_alias_revision if has_resource(name, type) else 0
func has_installed_model_binding(name: String) -> bool:
	return has_installed_archive_binding(name,2002)
func has_installed_archive_binding(name: String,type: int) -> bool:
	if recording!=null: return false
	var found:=location(name,type)
	return not found.is_empty() and found.layer.kind=="key"
func portrait_files() -> Array: return preload("res://systems/native_data/portrait_resources.gd").files(layers)
func resource_names(type: int) -> Array:
	var names: Dictionary={}; var suffix:=":"+str(type)
	for key in _development_entries:
		if str(key).ends_with(suffix): names[str(key).trim_suffix(suffix)]=true
	if resolved_ready:
		for key in resolved:
			if str(key).ends_with(suffix): names[str(key).trim_suffix(suffix)]=true
		return names.keys()
	for layer in layers:
		for key in layer.entries:
			if str(key).ends_with(suffix): names[str(key).trim_suffix(suffix)]=true
	return names.keys()
func raster_location(name: String) -> Dictionary:
	var selected_type := raster_type(name)
	return {"name":name.to_lower(), "type":selected_type} if selected_type != 0 else {}

# CExoKeyTable.Kind for the winning binding of one typed resource.
func resource_kind(name: String, type: int) -> int:
	var found := location(name, type)
	if found.is_empty(): return 0
	return found.layer.get("storage_class", 1 if found.layer.kind == "key" else 3)

func raster_type(name: String) -> int:
	# Resolve each typed alias and winning layer once. Storage rank decides
	# across formats. Earlier formats retain priority on equal storage ranks.
	var selected_type := 0
	var best_rank := RASTER_STORAGE_ORDER.size()
	for type in RASTER_FORMAT_ORDER:
		var storage := resource_kind(name, type)
		if storage == 0: continue
		var rank := RASTER_STORAGE_ORDER.find(storage)
		if rank < 0 or rank >= best_rank:
			continue
		selected_type = type
		best_rank = rank
		if rank == 0:
			break
	return selected_type
func recorded_texture_miss(name: String) -> bool:
	# This catalog is complete for the selected live session. An absent bitmap
	# is an authoritative lookup miss, unlike an unrecorded capture dependency.
	# Keep geometry/material colors; present/corrupt rasters and unresolved PLTs
	# remain preparation errors and do not become guessed replacement textures.
	return raster_location(name).is_empty() and not has_resource(name,6)
# A missing optional asset and an unreadable winning asset have different
# meanings. Pass the original name to each lookup so a typed alias applies once.
func resource_bytes(name: String, type: int) -> Variant:
	if not has_resource(name, type): return null
	var bytes := get_resource(name, type)
	if not failure.is_empty(): return failure
	if bytes.is_empty(): return "Empty resource %s:%d" % [name, type]
	return bytes

func get_resource(name: String, type: int) -> PackedByteArray:
	stats.source_requests+=1
	var original := name.to_lower()
	var canonical := _resolve_normalized_alias(original,type)
	var resident := PackedByteArray()
	# Installed UI preload keys use the authored source spelling. Through
	# an override, read the selected physical resource from the byte cache.
	if canonical == original and not _development_entries.has(canonical+":"+str(type)):
		if type in [3,6,2073,2033,2059]: resident=ItemIconSources.lookup(self,name,type)
		if resident.is_empty() and type in [3,2073,2033,2059]: resident=SpellbookIconSources.lookup(self,name,type)
	if not resident.is_empty():
		failure=""; stats.source_memory_hits+=1
		if recording!=null: recording.record(name,type,resident,"")
		return resident
	var key:=canonical+":"+str(type); var generation:=source_store.generation()
	var lease:=source_store.begin_data(key,generation); var bytes: PackedByteArray
	if lease.owner:
		bytes=_read_binding(canonical,type)
		var value:={"bytes":bytes,"error":failure}
		if failure.is_empty(): source_store.save_data(key,key,value,generation,bytes.size()+128)
		source_store.finish_data(key,generation,value)
	else:
		bytes=lease.value.bytes; failure=str(lease.value.error); stats.source_memory_hits+=1; stats.source_coalesced_wait_us+=int(lease.wait_us)
	if recording!=null: recording.record(name,type,bytes,failure)
	return bytes
func read_resource(name: String, type: int) -> PackedByteArray:
	return _read_binding(resolve_resource_alias(name,type),type)

# CX asks for one typed file. Resolve the server alias exactly once and
# use the same validated archive index as the normal catalog reader.
func texture_location(name: String, type: int) -> Variant:
	return TextureLocations.find(self, name, type)

func archive_entry(layer: Dictionary, entry: Dictionary, type: int, reader: RefCounted) -> Dictionary:
	var archive: Dictionary
	if layer.kind == "key":
		var path: String = layer.root.path_join(entry.bif)
		var began:=Time.get_ticks_usec()
		bif_store.mutex.lock()
		stats.bif_index_wait_us+=Time.get_ticks_usec()-began
		if not bif_store.entries.has(path):
			var index: Dictionary = reader.bif(path)
			if not reader.failure.is_empty(): bif_store.mutex.unlock(); failure = reader.failure; return {}
			stats.index_bytes += reader.index_bytes; bif_store.entries[path] = index; bif_store.builds += 1
		archive = bif_store.entries[path]
		bif_store.mutex.unlock()
		if int(entry.slot) < 0 or int(entry.slot) >= archive.entries.size(): failure = "KEY slot exceeds BIF table"; return {}
		entry = archive.entries[int(entry.slot)]
		if int(entry.type) != type: failure = "KEY/BIF resource type mismatch"; return {}
	else: archive = layer.archive
	return {"archive": archive, "entry": entry}

func _read_binding(name: String, type: int) -> PackedByteArray:
	failure = ""
	var found := _binding(name,type)
	if found.is_empty():
		LookupLog.missing(name, type)
		failure = "Resource not found: " + name + ":" + str(type)
		return PackedByteArray()
	var layer: Dictionary = found.layer; var entry: Dictionary = found.entry
	if layer.kind=="development":
		return entry.bytes.duplicate()
	if layer.kind=="loose":
		var began:=Time.get_ticks_usec()
		var loose:=Loose.new(); var payload:=loose.payload(entry)
		stats.loose_read_us+=Time.get_ticks_usec()-began
		if not loose.failure.is_empty(): failure=loose.failure; return PackedByteArray()
		stats.payload_bytes+=payload.size(); stats.reads+=1; return payload
	if layer.kind=="nwsync":
		var began:=Time.get_ticks_usec()
		var result: Dictionary=layer.store.resource(entry)
		stats.nwsync_read_us+=Time.get_ticks_usec()-began
		count_source_cache(result.get("timings",{}))
		for stage in ["wait","pipe","decode"]: stats["nwsync_"+stage+"_us"]+=int(result.get("timings",{}).get(stage+"_us",0))
		if result.has("error"): failure=result.error; return PackedByteArray()
		var original: PackedByteArray=result.bytes
		stats.payload_bytes+=original.size(); stats.reads+=1; return original
	var reader := Archive.new()
	var source := archive_entry(layer, entry, type, reader)
	if source.is_empty(): return PackedByteArray()
	var archive: Dictionary = source.archive
	entry = source.entry
	var began:=Time.get_ticks_usec()
	var bytes: PackedByteArray = reader.payload(archive, entry)
	stats.archive_read_us+=Time.get_ticks_usec()-began
	if not reader.failure.is_empty(): failure = reader.failure; return PackedByteArray()
	stats.payload_bytes += bytes.size(); stats.reads += 1
	return bytes
