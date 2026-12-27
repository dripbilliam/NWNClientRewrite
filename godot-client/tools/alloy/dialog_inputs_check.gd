extends SceneTree
# Resolve the local module's authored portrait with the same game rules and
# mounted catalog the client uses for a disclosed conversation speaker.
const Catalog = preload("res://systems/native_data/resource_catalog.gd")
const Talk = preload("res://systems/native_data/talk_text.gd")
const Table = preload("res://systems/native_data/two_da.gd")
const Rules = preload("res://systems/native_data/game_ui_rules.gd")
const Portraits = preload("res://systems/native_data/portrait_resources.gd")

func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 2 or not _read(args[0], args[1]):
		push_error("Missing installed conversation inputs")
		quit(1)
		return
	quit(0)

func _read(install: String, path: String) -> bool:
	var catalog := Catalog.new()
	if not catalog.mount_install(install): return false
	var text := Talk.new()
	var parser := Table.new()
	text.publish_table("portraits", parser.parse(catalog.read_resource("portraits", 2017).get_string_from_ascii()))
	if not parser.failure.is_empty(): return false
	var rules := Rules.new()
	rules.text = text
	var pages: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if not pages is Array or pages.size() != 2: return false
	var names := PackedStringArray()
	for node in pages:
		var requested: String = rules.portrait({"replicated": node.appearance}, 3)
		if requested.is_empty(): return false
		var name := Portraits.sized(requested.left(-1), 3, catalog.has_resource)
		if not Portraits.exists(name, catalog.has_resource): return false
		names.append(name)
	var output := FileAccess.open(path + ".portraits", FileAccess.WRITE)
	if output == null: return false
	output.store_string(JSON.stringify(names))
	output.close()
	print("Installed dialog portrait ", names[0])
	return true