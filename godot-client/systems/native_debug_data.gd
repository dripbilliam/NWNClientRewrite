extends RefCounted

const Streams := preload("res://systems/native_server_audio_streams.gd")
const Roles := preload("res://systems/native_data/player_identity.gd")
const MAX_PASSWORD_LENGTH := 254
const Catalog := preload("res://systems/native_data/resource_catalog.gd")
const Extensions := preload("res://systems/native_data/resource_extensions.gd")
const LookupLog := preload("res://systems/native_data/resource_lookup_log.gd")

const EMPTY := "—"
const CACHE_ROWS := [
	"Used", "Allocatable", "Physical Memory", "Freelist Size", "Total Demands",
	"Cache Hits", "Cache Hit Ratio", "Resource Lookup Failures", "Last Failed Lookup",
]

var _catalog_source: Callable
var _stream_source: Callable
var _read_scope: Callable
var _sender: Callable
var _catalog_id := -1
var _store_id := 0
var _next_refresh := 0
var _values: Dictionary = {}
var _sources: Array[Dictionary] = []
var _stream_id := 0
var _source := 0
var _scope: Array = []

func configure(catalog_source: Callable, stream_source: Callable, read_scope: Callable, sender: Callable) -> void:
	reset()
	_catalog_source = catalog_source
	_stream_source = stream_source
	_read_scope = read_scope
	_sender = sender

func reset() -> void:
	_catalog_id = -1
	_store_id = 0
	_next_refresh = 0
	_values.clear()
	_sources = []
	_stream_id = 0
	_scope = []

static func dm_scope(read_scope: Callable) -> Array:
	if not read_scope.is_valid(): return []
	var current: Variant = read_scope.call()
	if not current is Dictionary: return []
	var role := Roles.permission(current.get("gameMasterPermission"))
	if not role.available: return []
	if not Roles.integer(current.get("connection"), 0x1fffffffffffff) or not Roles.integer(current.get("generation"), 0x1fffffffffffff): return []
	for id: String in ["areaId", "actorId"]:
		if not Roles.integer(current.get(id), 0xffffffff) or int(current[id]) == Roles.INVALID: return []
	return [int(current.connection), int(current.generation), int(current.areaId), int(current.actorId), role.permission]

static func send_dm(captured: Array, current: Array, password: Variant, sender: Callable) -> bool:
	if current.is_empty() or captured != current or not sender.is_valid(): return false
	var is_dm: bool = current[4]
	if not is_dm and (not password is String or password.length() > MAX_PASSWORD_LENGTH): return false
	var message := {
		"kind": "native-player-dm-logout" if is_dm else "native-player-dm-login",
		"connection": current[0], "generation": current[1], "areaId": current[2], "actorId": current[3],
	}
	if not is_dm: message.password = password
	sender.call(message)
	message.erase("password")
	return true

func resource_snapshot(force: bool = false) -> Dictionary:
	var catalog := _catalog_source.call() as Catalog if _catalog_source.is_valid() else null
	var current := catalog.get_instance_id() if is_instance_valid(catalog) else 0
	# Remounts can replace the source store on the same catalog. Busy
	# metadata may retain the last reading only for that exact store.
	var cache := catalog.source_store if is_instance_valid(catalog) else null
	var store_id := cache.get_instance_id() if is_instance_valid(cache) else 0
	if current != _catalog_id or store_id != _store_id:
		_catalog_id = current
		_store_id = store_id
		_next_refresh = 0
		for caption: String in CACHE_ROWS: _values[caption] = EMPTY
	var now := Time.get_ticks_msec()
	if force or now >= _next_refresh:
		_next_refresh = now + 1000
		_values["Physical Memory"] = _bytes(int(OS.get_memory_info().get("physical", -1)))
		_update_lookup()
		if is_instance_valid(cache):
			var state := cache.snapshot()
			if not state.metadata_busy: _update_cache(state)
		if is_instance_valid(catalog):
			_sources = catalog.debug_mounted_sources()
		else:
			_sources = []
	var metrics: Array[Dictionary] = []
	for caption: String in CACHE_ROWS:
		metrics.append({"label": caption, "value": _values[caption]})
	return {"metrics": metrics, "sources": _sources.duplicate(true)}

func _update_lookup() -> void:
	var state := LookupLog.debug_snapshot()
	if state.is_empty():
		return
	_values["Resource Lookup Failures"] = str(state.count)
	var extension: Variant = Extensions.TYPES.find_key(state.type)
	var last := EMPTY if state.name.is_empty() else "%s.%s" % [state.name, "" if extension == null else extension]
	_values["Last Failed Lookup"] = last

func _update_cache(state: Dictionary) -> void:
	var hits := int(state.get("hits", 0))
	var demands := hits + int(state.get("misses", 0)) + int(state.get("coalesced", 0))
	_values["Used"] = _bytes(int(state.get("estimated_bytes", -1)))
	_values["Allocatable"] = _bytes(int(state.get("maximum_bytes", -1)))
	_values["Total Demands"] = EMPTY if state.is_empty() else str(demands)
	_values["Cache Hits"] = EMPTY if state.is_empty() else str(hits)
	_values["Cache Hit Ratio"] = EMPTY if demands == 0 else "%.1f%%" % (100.0 * hits / demands)

func _bytes(value: int) -> String:
	return EMPTY if value < 0 else String.humanize_size(value)

func _streams() -> Streams:
	return _stream_source.call() as Streams if _stream_source.is_valid() else null

func snapshot(resources: bool, sound: bool, dm: bool) -> Dictionary:
	var result := resource_snapshot() if resources else {"metrics": [], "sources": []}
	if not resources: _next_refresh = 0
	var streams: Streams = _streams() if sound else null
	var current := streams.get_instance_id() if is_instance_valid(streams) else 0
	if _stream_id != current:
		_source += 1
		_stream_id = current
	result.source = _source
	result.maxGain = float(Streams.MAX_GAIN)
	var rows: Array[Dictionary] = []
	if is_instance_valid(streams):
		for row in streams.debug_streams():
			rows.append({"slot": row.slot, "playback": row.playback, "name": row.name,
				"loop": row.loop, "fading": row.fading, "gain": float(row.gain),
				"position": row.position, "length": row.length})
	result.streams = rows
	_scope = dm_scope(_read_scope) if dm else []
	result.scope = _scope.duplicate()
	return result

func dispatch(event: Dictionary) -> bool:
	var password: Variant = event.get("password", "")
	event.erase("password")
	if event.get("kind") == "dm":
		var captured: Variant = event.get("scope")
		if not captured is Array or _scope.is_empty() or captured.size() != _scope.size(): return false
		for index in 4:
			if not Roles.integer(captured[index], 0x1fffffffffffff) or captured[index] != _scope[index]: return false
		if not captured[4] is bool or captured[4] != _scope[4]: return false
		return send_dm(_scope, dm_scope(_read_scope), password, _sender)
	if event.get("kind") != "stream" or _stream_id == 0: return false
	if not Roles.integer(event.get("source"), 0x1fffffffffffff) or event.source != _source: return false
	if not Roles.integer(event.get("slot"), Streams.SLOT_COUNT - 1): return false
	# Playback is the live stream's full signed ObjectID. Never accept a
	# rounded JSON float as proof of ownership.
	var playback: Variant = event.get("playback")
	if not playback is int: return false
	var command: Variant = event.get("command")
	var value: Variant = event.get("value")
	if not (command is String or command is StringName): return false
	if command == "loop" and not value is bool: return false
	if command in ["seek", "gain"] and (not (value is int or value is float) or not is_finite(value)): return false
	var streams := _streams()
	if not is_instance_valid(streams) or streams.get_instance_id() != _stream_id: return false
	return streams.debug_stream_command(int(event.slot), playback, StringName(command), value)
