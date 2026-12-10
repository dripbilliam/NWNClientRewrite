extends RefCounted

const VERSION := 1
const LIMIT := 24
const SECTION := "character-hud-layouts"
const CHARACTERS := "character-hud-labels"
const WINDOWS := ["inventory", "character-sheet", "spellbook", "area-map", "journal", "players"]
const CHAT_DEFAULTS := {"width":720, "x":0, "bottom":0, "split":false, "height0":134.0, "height1":134.0, "expanded0":134.0, "expanded1":134.0}
const QUICKBAR_DEFAULTS := {"banks":1, "side_by_side":false, "scale":1.0, "placement":Vector2(-1, -1), "positions":{}, "hidden":false}

var path := ""

func configure(layout_path: String) -> void:
	path = "" if layout_path.is_empty() else layout_path.get_basename() + ".hud-profiles.cfg"

static func valid_identity(value: String) -> bool:
	return value.length() == 64 and value.to_lower() == value and value.is_valid_hex_number(false)

static func profile_name(value: String) -> String:
	return value.replace("\n", " ").replace("\r", " ").replace("\t", " ").strip_edges().left(40)

static func bounded(value: Variant, low: float, high: float, original: float) -> float:
	return clampf(float(value), low, high) if (value is float or value is int) and is_finite(float(value)) else original

static func normalized(value: Variant) -> bool:
	return value is Vector2 and value.is_finite() and value.clamp(Vector2.ZERO, Vector2.ONE) == value

static func clean_chat(value: Variant) -> Dictionary:
	if not value is Dictionary: return CHAT_DEFAULTS.duplicate()
	var result := CHAT_DEFAULTS.duplicate()
	result.width = int(bounded(value.get("width"), 320.0, 2040.0, result.width))
	result.x = int(bounded(value.get("x"), 0.0, 4096.0, result.x))
	result.bottom = int(bounded(value.get("bottom"), 0.0, 4096.0, result.bottom))
	result.split = value.get("split") == true
	for key in ["height0", "height1", "expanded0", "expanded1"]:
		result[key] = bounded(value.get(key), 67.0, 4096.0, result[key])
	return result

static func clean_quickbar(value: Variant) -> Dictionary:
	var result := QUICKBAR_DEFAULTS.duplicate(true)
	if not value is Dictionary: return result
	result.banks = int(bounded(value.get("banks"), 1.0, 3.0, 1.0))
	result.side_by_side = value.get("side_by_side") == true
	result.scale = bounded(value.get("scale"), 0.5, 2.0, 1.0)
	if normalized(value.get("placement")): result.placement = value.placement
	var positions: Variant = value.get("positions")
	if positions is Dictionary:
		for bank in range(3):
			if normalized(positions.get(bank)): result.positions[bank] = positions[bank]
	result.hidden = value.get("hidden") == true
	return result

static func clean(value: Variant) -> Dictionary:
	if not value is Dictionary: return {}
	var panels: Dictionary = {}
	var windows: Variant = value.get("windows")
	if windows is Dictionary:
		for key in WINDOWS:
			var row: Variant = windows.get(key)
			if not row is Dictionary: continue
			var entry := {}
			if normalized(row.get("position")): entry.position = row.position
			if row.get("visible") is bool: entry.visible = row.visible
			if not entry.is_empty(): panels[key] = entry
	var character_height := bounded(value.get("character_height"), 140.0, 4096.0, -1.0)
	var map_level := int(bounded(value.get("map_level"), 0.0, 2.0, 1.0))
	return {"windows":panels, "chat":clean_chat(value.get("chat")), "quickbar":clean_quickbar(value.get("quickbar")),
		"character_height":character_height, "map_level":map_level}

func load_profiles(identity: String) -> Dictionary:
	if not valid_identity(identity) or path.is_empty(): return {}
	var config := ConfigFile.new()
	if config.load(path) != OK or config.get_value("format", "version", 0) != VERSION: return {}
	var saved: Variant = config.get_value(SECTION, identity, {})
	if not saved is Dictionary: return {}
	var result := {}
	for key in saved:
		if not key is String or profile_name(key) != key or key.is_empty() or result.size() >= LIMIT: continue
		var layout := clean(saved[key])
		if not layout.is_empty(): result[key] = layout
	return result

func remember_character(identity: String, label: String) -> bool:
	var name := profile_name(label)
	if path.is_empty() or not valid_identity(identity) or name.is_empty(): return false
	var config := ConfigFile.new()
	var loaded := config.load(path)
	if loaded != OK and loaded != ERR_FILE_NOT_FOUND: return false
	if loaded == OK and config.get_value("format", "version", 0) != VERSION: return false
	if config.get_value(CHARACTERS, identity, "") == name: return true
	config.set_value(CHARACTERS, identity, name)
	return _save_config(config)

func transfer_characters() -> Array[Dictionary]:
	var choices: Array[Dictionary] = []
	if path.is_empty(): return choices
	var config := ConfigFile.new()
	if config.load(path) != OK or config.get_value("format", "version", 0) != VERSION: return choices
	var names := {}
	if config.has_section(SECTION):
		for identity in config.get_section_keys(SECTION):
			if valid_identity(identity) and config.get_value(SECTION, identity) is Dictionary:
				names[identity] = ""
	if config.has_section(CHARACTERS):
		for identity in config.get_section_keys(CHARACTERS):
			if not valid_identity(identity): continue
			var value: Variant = config.get_value(CHARACTERS, identity)
			var name := profile_name(value) if value is String else ""
			if not name.is_empty(): names[identity] = name
	var identities := names.keys()
	identities.sort()
	var unnamed := 0
	for identity in identities:
		var label: String = names[identity]
		if label.is_empty():
			unnamed += 1
			label = "Saved character %d" % unnamed
		choices.append({"id": identity, "label": label})
	choices.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		var order: int = a.label.nocasecmp_to(b.label)
		return a.id < b.id if order == 0 else order < 0)
	return choices

func save_profiles(identity: String, profiles: Dictionary) -> bool:
	if not valid_identity(identity) or path.is_empty() or profiles.size() > LIMIT: return false
	var config := ConfigFile.new()
	var loaded := config.load(path)
	if loaded != OK and loaded != ERR_FILE_NOT_FOUND: return false
	if loaded == OK and config.get_value("format", "version", 0) != VERSION: return false
	var result := {}
	for key in profiles:
		if not key is String or profile_name(key) != key or key.is_empty(): return false
		var layout := clean(profiles[key])
		if layout.is_empty(): return false
		result[key] = layout
	config.set_value(SECTION, identity, result)
	return _save_config(config)

func _save_config(config: ConfigFile) -> bool:
	config.set_value("format", "version", VERSION)
	var temporary := "%s.%d.%d.tmp" % [path, OS.get_process_id(), Time.get_ticks_usec()]
	var saved := config.save(temporary)
	if saved == OK: saved = DirAccess.rename_absolute(temporary, path)
	if saved != OK and FileAccess.file_exists(temporary): DirAccess.remove_absolute(temporary)
	return saved == OK
