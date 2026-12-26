extends SceneTree
# Read installed player-facing rows using the same table, language and
# revision producer as the client. Only the private fixture receives them.
const Catalog = preload("res://systems/native_data/resource_catalog.gd")
const Talk = preload("res://systems/native_data/talk_text.gd")
const Table = preload("res://systems/native_data/two_da.gd")
const BarCheck = preload("res://tools/alloy/quickbar_spell_check.gd")
const Bar = preload("res://tools/alloy/quickbar_icons.gd")
const Data = preload("res://tools/alloy/cx_spell_data.gd")

func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 2 or not _read(args[0], args[1]):
		push_error("Installed CX spell data unavailable")
		quit(1)
		return
	quit(0)

func _read(install: String, path: String) -> bool:
	var catalog := Catalog.new()
	var text := Talk.new()
	if not catalog.mount_install(install) or not text.base.open_file(install.path_join("lang/en/data/dialog.tlk")):
		return false
	var parser := Table.new()
	text.publish_table("spells", parser.parse(catalog.read_resource("spells", 2017).get_string_from_ascii()))
	if not parser.failure.is_empty(): return false
	text.publish_table("iprp_spells", parser.parse(catalog.read_resource("iprp_spells", 2017).get_string_from_ascii()))
	if not parser.failure.is_empty(): return false
	text.publish_table("feat", parser.parse(catalog.read_resource("feat", 2017).get_string_from_ascii()))
	if not parser.failure.is_empty(): return false
	var rules := preload("res://systems/native_data/game_ui_rules.gd").new()
	rules.text = text
	var feat_icons := []
	for i in text.tables.feat.orderedRows.size():
		feat_icons.append(rules.icon("feat", i).to_lower())
	var bar := Bar.spell_columns(text.tables)
	if bar.is_empty(): return false
	var samples := []
	for sample in BarCheck.CASES:
		var item: Variant = BarCheck.read_item(catalog.read_resource(sample[0], 2025), sample)
		if item is String:
			push_error(item)
			return false
		var prop: Dictionary = item.PropertiesList[0]
		samples.append({"base":item.BaseItem, "property":prop.PropertyName, "sub":prop.Subtype, "queries":sample[3]})
	bar.samples = samples
	text.publish_table("baseitems", parser.parse(catalog.read_resource("baseitems", 2017).get_string_from_ascii()))
	if not parser.failure.is_empty(): return false
	var players: Variant = JSON.parse_string(FileAccess.get_file_as_string(OS.get_environment("NWNANALOG_SPELL_PLAYERS")))
	if not players is Array: return false
	var artwork := []
	for player in players:
		if not player.has("itemButtons"): continue
		for item in player.items:
			var icon: Variant = Bar.item_icon({"text":text, "catalog":catalog}, item, int(player.gender), false)
			if icon is String:
				push_error(icon)
				return false
			icon.id = int(item.id)
			artwork.append(icon)
	if artwork.size() != 4: return false
	bar.itemArt = artwork
	var labels := []
	var fields := PackedInt32Array()
	var error := Data.spell_rows(text, labels, fields, true)
	if not error.is_empty():
		push_error(error)
		return false
	var count: int = text.tables.spells.orderedRows.size()
	if count == 0 or fields.size() != count * 16 or labels.size() != count * 5: return false
	var old_labels := []
	var old := PackedInt32Array()
	if not Data.spell_rows(text, old_labels, old, false).is_empty() or old_labels != labels or old.size() != count * 15:
		return false
	for i in count:
		for j in 15:
			if old[i * 15 + j] != fields[i * 16 + j]: return false
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null: return false
	file.store_string(JSON.stringify({"labels": labels, "fields": fields, "bar": bar, "featIcons": feat_icons}))
	file.close()
	print("Installed CX spell rows ", count, " retained=15 current=16")
	return true