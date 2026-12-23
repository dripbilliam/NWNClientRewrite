extends RefCounted

signal request(value: Dictionary)
signal changed

const NAME_LIMIT := 64

# The reply carries only a requestId. Never reuse one across editor lifetimes.
static var _serial := 0

var _open := false
var _pending := 0
var revision := 0
var profiles: Array = []
var sources: Array = []
var profile_index := 0
var profile_name := ""
var available_ids: Array[String] = []
var ordered_ids: Array = []
var left := -1
var right := -1
var status := ""
var details := ""

func _changed() -> void:
	revision += 1
	changed.emit()

func request_profiles() -> void:
	if _pending != 0: return
	_open = true
	_send("mod-profiles-list")

func close() -> void:
	if not _open: return
	_open = false
	_pending = 0
	profiles.clear()
	sources.clear()
	profile_index = 0
	profile_name = ""
	_refresh_sources()
	status = ""
	details = ""
	_changed()

func _send(kind: String, value: Dictionary = {}) -> void:
	_serial += 1
	_pending = _serial
	var ticket := _pending
	status = "Reading local mod profiles…"
	details = ""
	_changed()
	if _pending == ticket:
		request.emit({"kind": kind, "requestId": ticket, "value": value})

func _integer(value: Variant) -> bool:
	return value is int or (value is float and is_finite(value) and value == floorf(value))

func receive(message: Dictionary) -> void:
	if not _open or _pending == 0: return
	if message.get("kind", "mod-profiles-result") != "mod-profiles-result": return
	var ticket: Variant = message.get("requestId")
	if not _integer(ticket) or ticket != _pending: return
	_pending = 0
	var result: Variant = message.get("result")
	if not result is Dictionary:
		status = str(message.get("error", "Could not read local mod profiles."))
		_changed()
		return
	profiles = result.profiles.duplicate(true)
	sources = result.available.duplicate(true)
	var active := str(result.active)
	profile_index = 0
	for index in profiles.size():
		if profiles[index].id == active: profile_index = index + 1
	_refresh_sources()
	var lines: PackedStringArray = []
	for issue: Dictionary in result.issues:
		lines.append(_source_name(str(issue.get("sourceId", ""))) + " · " + str(issue.message))
	for conflict: Dictionary in result.conflicts:
		var alternatives: PackedStringArray = []
		for candidate: Dictionary in conflict.candidates:
			alternatives.append(str(candidate.name))
		lines.append("%s (%d) · %s wins over %s" % [conflict.resRef, int(conflict.type), conflict.winner.name,
			", ".join(alternatives.slice(1))])
	details = "\n".join(lines)
	if active.is_empty():
		status = "Original resource order is selected."
	else:
		status = "%d local conflicts%s. Server-required content keeps its priority." % [
			int(result.conflictCount), " (partial list)" if result.conflictsTruncated else ""]
	_changed()

func _profile() -> Dictionary:
	return profiles[profile_index - 1] if profile_index > 0 else {}

func _source_name(id: String) -> String:
	for row: Dictionary in sources:
		if row.id == id: return str(row.name)
	return id

func _refresh_sources() -> void:
	left = -1
	right = -1
	ordered_ids = []
	available_ids.clear()
	if profile_index == 0:
		for row: Dictionary in sources:
			if row.enabledByDefault: ordered_ids.append(row.id)
	else:
		ordered_ids = _profile().order
	for source: Dictionary in sources:
		if source.id not in ordered_ids: available_ids.append(source.id)

func _describe_source(id: String) -> void:
	for source: Dictionary in sources:
		if source.id != id: continue
		var dependencies: PackedStringArray = []
		for required: String in source.requires:
			dependencies.append(_source_name(required))
		status = "%s · %s" % [source.kind, source.name]
		if not dependencies.is_empty(): status += " · Requires " + ", ".join(dependencies)
		return
	status = "This source is missing."

func data() -> Dictionary:
	var names: Array[String] = ["Original"]
	for profile: Dictionary in profiles: names.append(profile.name)
	return {
		"profiles": names, "profile": profile_index, "name": profile_name,
		"available": available_ids.map(_source_name), "ordered": ordered_ids.map(_source_name),
		"left": left, "right": right, "busy": _pending != 0,
		"status": status, "details": details, "revision": revision,
	}

func action(id: String, value: Variant) -> void:
	if not _open or _pending != 0: return
	if id == "@name":
		if not value is String or value.length() > NAME_LIMIT or profile_name == value: return
		profile_name = value
		_changed()
		return
	if id in ["@profile", "@available", "@ordered"]:
		if not value is Dictionary or not _integer(value.get("revision")) or value.revision != revision: return
		if not _integer(value.get("index")): return
		var index := int(value.index)
		if index < 0: return
		if id == "@profile":
			if index > profiles.size() or index == profile_index: return
			profile_index = index
			_unsaved()
			return
		if id == "@available":
			if index >= available_ids.size(): return
			left = index
			_describe_source(available_ids[index])
		else:
			if index >= ordered_ids.size(): return
			right = index
			_describe_source(ordered_ids[index])
		_changed()
		return
	if not _integer(value) or value != revision: return
	var current := _profile()
	match id:
		"@modSave", "@original":
			var active := "" if id == "@original" or current.is_empty() else str(current.id)
			_send("mod-profiles-save", {"active": active, "profiles": profiles.duplicate(true)})
			return
		"@new":
			var title := profile_name.strip_edges()
			if title.is_empty() or profiles.size() >= 32:
				status = "Enter a name and keep at most 32 profiles."
				_changed()
				return
			var profile_id := "profile-" + Crypto.new().generate_random_bytes(10).hex_encode()
			profiles.append({"id": profile_id, "name": title, "order": ordered_ids.duplicate()})
			profile_index = profiles.size()
			profile_name = ""
		"@rename":
			if current.is_empty() or profile_name.strip_edges().is_empty(): return
			current.name = profile_name.strip_edges()
			profile_name = ""
		"@enable":
			if current.is_empty() or left < 0: return
			ordered_ids.append(available_ids[left])
		"@disable":
			if current.is_empty() or right < 0: return
			ordered_ids.remove_at(right)
		"@raise", "@lower":
			if current.is_empty() or right < 0: return
			var destination := right + (-1 if id == "@raise" else 1)
			if destination < 0 or destination >= ordered_ids.size(): return
			var moved: String = ordered_ids.pop_at(right)
			ordered_ids.insert(destination, moved)
			_unsaved(destination)
			return
		_: return
	_unsaved()

func _unsaved(selected: int = -1) -> void:
	_refresh_sources()
	right = selected
	details = ""
	status = "Save and check conflicts to update the results for this profile."
	_changed()
