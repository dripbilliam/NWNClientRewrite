extends RefCounted
## User-authored layout metadata only. Selection always resolves a live menu row.
const FILE := "user://native-context-drawer.cfg"
const LAYOUT := "layout"
const MAX_FOLDERS := 32
const MAX_RULES := 256
const ENTRY_FIELDS := ["action", "icon", "labelRef", "interaction", "operation", "command", "activityId", "modeId", "panel", "spellId", "featId", "auxiliary", "payload", "index"]
const MENU_FIELDS := ["kind", "classId", "classIndex", "level", "metamagic", "parent", "start", "cursor", "page"]
const BINDING_FIELDS := ["type", "intParam", "spellId", "featId", "classIndex", "metamagic", "domainLevel"]

var path := FILE
var failure := ""
var cache: ConfigFile

static func blank() -> Dictionary:
	return {"folders": {}, "rules": {}, "order": []}

static func stable_scope(profile: String, context: String, branch: Array[String]) -> String:
	if profile.is_empty() or context.is_empty() or branch.has(""):
		return ""
	return JSON.stringify([profile, context, branch]).sha256_text()

static func shape(source: Dictionary, keys: Array) -> Array:
	# Preserve declared field order. Labels, use counts, target ids and slots
	# can change while the same action is still available.
	var result: Array = []
	for key in keys:
		var value: Variant = source.get(key)
		if value is String or value is bool or value is int or (value is float and is_finite(value)):
			result.append([key, value])
	return result

static func action_key(entry: Dictionary) -> String:
	var identity := str(entry.get("drawerKey", ""))
	if not identity.is_empty():
		return ("owner:" + identity).sha256_text()
	if str(entry.get("action", "")).is_empty():
		return ""
	var menu: Variant = entry.get("menu", {})
	var binding: Variant = entry.get("binding", {})
	return JSON.stringify([shape(entry, ENTRY_FIELDS), shape(menu, MENU_FIELDS) if menu is Dictionary else [], shape(binding, BINDING_FIELDS) if binding is Dictionary else []]).sha256_text()

static func live_keys(entries: Array) -> Dictionary:
	var by_slot: Dictionary = {}
	var counts: Dictionary = {}
	for entry in entries:
		var key := action_key(entry)
		if key.is_empty(): continue
		by_slot[int(entry.slot)] = key
		counts[key] = int(counts.get(key, 0)) + 1
	for slot in by_slot.keys():
		if counts[by_slot[slot]] != 1: by_slot.erase(slot)
	return by_slot

static func normalized(source: Variant) -> Dictionary:
	var result := blank()
	if not source is Dictionary: return result
	var folders: Variant = source.get("folders", {})
	if folders is Dictionary:
		for id in folders:
			var name: Variant = folders[id]
			if id is String and name is String and not name.is_empty() and name.length() <= 48 and id == name.to_lower():
				result.folders[id] = name
				if result.folders.size() >= MAX_FOLDERS: break
	var rules: Variant = source.get("rules", {})
	if rules is Dictionary:
		for key in rules:
			if not key is String or not key.is_valid_hex_number(false) or key.length() != 64 or not rules[key] is Dictionary: continue
			var rule: Dictionary = rules[key]
			var folder: Variant = rule.get("folder", "")
			var pinned: bool = rule.get("pinned") == true
			var hidden: bool = rule.get("hidden") == true
			if not folder is String or not result.folders.has(folder): folder = ""
			if pinned or hidden or not folder.is_empty(): result.rules[key] = {"pinned": pinned, "hidden": hidden, "folder": folder}
			if result.rules.size() >= MAX_RULES: break
	var order: Variant = source.get("order", [])
	if order is Array:
		for key in order:
			if key is String and key.length() == 64 and key.is_valid_hex_number(false) and not result.order.has(key):
				result.order.append(key)
				if result.order.size() >= MAX_RULES: break
	return result

func read(scope: String) -> Dictionary:
	if scope.is_empty(): return blank()
	if cache == null:
		cache = ConfigFile.new()
		var loaded := cache.load(path) if not path.is_empty() else OK
		if loaded not in [OK, ERR_FILE_NOT_FOUND]:
			failure = "Drawer preferences could not be read."
			cache.clear()
	return normalized(cache.get_value(scope, LAYOUT, {}))

func write(scope: String, layout: Dictionary) -> bool:
	if scope.is_empty(): return false
	var value := normalized(layout)
	if path.is_empty():
		if cache == null: cache = ConfigFile.new()
		cache.set_value(scope, LAYOUT, value)
		return true
	# Other drawer owners can share this file. Reread before replacing one scope.
	var updated := ConfigFile.new()
	var error := updated.load(path)
	if error not in [OK, ERR_FILE_NOT_FOUND]:
		failure = "Drawer preferences could not be read."
		return false
	if value == blank():
		if updated.has_section(scope): updated.erase_section(scope)
	else:
		updated.set_value(scope, LAYOUT, value)
	var file := ProjectSettings.globalize_path(path)
	var temporary := file + ".%d.drawer.tmp" % OS.get_process_id()
	error = updated.save(temporary)
	if error == OK:
		error = DirAccess.rename_absolute(temporary, file)
	if error != OK:
		if FileAccess.file_exists(temporary): DirAccess.remove_absolute(temporary)
		failure = "Drawer preferences could not be saved."
		return false
	cache = updated
	failure = ""
	return true
