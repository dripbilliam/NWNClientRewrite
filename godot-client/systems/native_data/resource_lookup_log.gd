extends RefCounted
## The stock resource manager shares one last-miss slot across resource sources.
const Extensions = preload("res://systems/native_data/resource_extensions.gd")
const QUIET_TYPES := [2022, 2072, 2078] # TXI, MTR, LOD

static var _mutex := Mutex.new()
static var _enabled := false
static var _last_missing := ""
static var _last_missing_type := -1
static var _miss_count := 0

static func set_enabled(value: bool) -> void:
	_mutex.lock()
	_enabled = value
	_mutex.unlock()

static func debug_snapshot() -> Dictionary:
	if not _mutex.try_lock():
		return {}
	var state := {"name": _last_missing, "type": _last_missing_type, "count": _miss_count}
	_mutex.unlock()
	return state

static func missing(name: String, type: int) -> void:
	if type in QUIET_TYPES:
		return
	# This stream accepts resource references only. Invalid callers may have
	# supplied a local path or a URL as the catalog key.
	if name.length() > 16 or "/" in name or "\\" in name or ":" in name:
		return
	_mutex.lock()
	if name.nocasecmp_to(_last_missing) != 0:
		# Native GetKeyEntry advances the duplicate check even with logging off.
		_last_missing = name
		_last_missing_type = type
		_miss_count += 1
		if _enabled:
			var extension: Variant = Extensions.TYPES.find_key(type)
			print("[ResMan] Resource %s.%s not found" % [name.c_escape(), "" if extension == null else extension])
	_mutex.unlock()
