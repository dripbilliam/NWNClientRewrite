extends RefCounted

const Tiles := preload("res://systems/native_render/stock_second_story_tiles.gd")
const SECTION := "graphics.second-story-tiles"
const KEY := "graphics.second-story-tiles.mode"
const DEFAULT := Tiles.Mode.NEVER
const LABELS := [["Always", Tiles.Mode.ALWAYS], ["Auto", Tiles.Mode.AUTO], ["Never", Tiles.Mode.NEVER]]

static func valid(value: Variant) -> bool:
	return value is int and value in [Tiles.Mode.ALWAYS, Tiles.Mode.AUTO, Tiles.Mode.NEVER]

# Scene::SetGeomFadeProperties consumes the stock flag for this option.
static func geometry_flag(mode: int) -> int:
	return (1 << mode) if valid(mode) else 0

static func load_mode(saved: ConfigFile, installed_profile: String) -> int:
	var value: Variant = saved.get_value(SECTION, "mode", "")
	if valid(value):
		return value
	if installed_profile.is_empty():
		return DEFAULT
	var file := FileAccess.open(installed_profile.path_join("settings.tml"), FileAccess.READ)
	if file == null:
		return DEFAULT
	var in_section := false
	while not file.eof_reached():
		var line := file.get_line().get_slice("#", 0).strip_edges()
		if line.begins_with("["):
			if in_section:
				break
			in_section = line == "[" + SECTION + "]"
			continue
		if not in_section or not line.contains("=") or line.get_slice("=", 0).strip_edges() != "mode":
			continue
		var raw := line.substr(line.find("=") + 1).strip_edges()
		if raw.is_valid_int() and valid(raw.to_int()):
			return raw.to_int()
	return DEFAULT
