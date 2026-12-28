extends SceneTree
# Read installed player-facing rows using the same table, language and
# revision producer as the client. Only the private fixture receives them.
const Catalog = preload("res://systems/native_data/resource_catalog.gd")
const Talk = preload("res://systems/native_data/talk_text.gd")
const Table = preload("res://systems/native_data/two_da.gd")
const BarCheck = preload("res://tools/alloy/quickbar_spell_check.gd")
const Bar = preload("res://tools/alloy/quickbar_icons.gd")
const Data = preload("res://tools/alloy/cx_spell_data.gd")

func _spell_classes(desktop, catalog, parser, players: Array) -> Dictionary:
	var text = desktop.rules.text
	desktop.ability_rules.rules = desktop.rules
	desktop.spell_rules.rules = desktop.rules
	desktop.spell_rules.abilities = desktop.ability_rules
	var data := Data.new()
	data.setup(desktop)
	var packets := {}
	for name in ["classes", "racialtypes", "ruleset"]:
		text.publish_table(name, parser.parse(catalog.read_resource(name, 2017).get_string_from_ascii()))
		if not parser.failure.is_empty(): return {}
	var columns := Data.Columns.columns(text.tables.classes)
	for player in players:
		var actor: Dictionary = player.spellSource
		for name in desktop.spell_rules.dependencies(actor):
			if text.tables.has(name) or not catalog.has_resource(name, 2017): continue
			text.publish_table(name, parser.parse(catalog.read_resource(name, 2017).get_string_from_ascii()))
			if not parser.failure.is_empty(): return {}
		var classes: Array = actor.replicated.stats.classes
		var received := []
		var receive := func(index, title, fields, spells, levels, known, slots) -> String:
			if index != received.size(): return "Spell class index changed"
			received.append({"title":title, "fields":fields, "spells":spells, "levels":levels, "known":known, "slots":slots})
			return ""
		for index in classes.size():
			var book: Dictionary = actor.playerState.spellbooks[str(index)]
			var error := data.publish_class(actor, index, classes[index], book, columns, receive)
			if not error.is_empty():
				push_error(error)
				return {}
		packets[player.facts.characterKey] = received
	return {"count":text.tables.classes.orderedRows.size(), "players":packets}

func _target_actions(desktop, labels: Array, count: int) -> Array:
	if not ClassDB.class_has_method(&"NwnAlloy", &"cx_spell_catalog") or ClassDB.class_has_method(&"NwnAlloy", &"cx_spell_table"):
		return []
	var result := []
	desktop.target = {"type":40}
	if desktop.target_spell_id() != -1 or desktop.target_allowed_pairs() != PackedInt32Array([5,17,6,17,7,17,9,17,10,17]): return []
	desktop.target = {"type":45, "objectMask":513, "cursor":103, "badCursor":105}
	if desktop.target_spell_id() != -1 or desktop.target_allowed_pairs() != PackedInt32Array([5,103,2,103]): return []
	desktop.target = {"type":7}
	if desktop.target_allowed_pairs() != PackedInt32Array([5,7,9,7,10,7]): return []
	# Identical recipient kinds still carry different physical cursors.
	desktop.objects[1] = {"item":{"properties":[{"type":80},{"type":70}]}}
	desktop.target = {"type":1, "itemId":1, "intParam":0}
	if desktop.target_spell_id() != -1 or desktop.target_allowed_pairs() != PackedInt32Array([2,55,5,55,10,55,9,55]): return []
	desktop.target.intParam = 1
	if desktop.target_spell_id() != -1 or desktop.target_allowed_pairs() != PackedInt32Array([2,33,5,33,10,33,9,33]): return []
	desktop.objects.clear()
	for i in count:
		if str(labels[i * 5]).strip_edges().is_empty(): continue
		desktop.target = {"type":2, "intParam":i}
		var spell: int = desktop.target_spell_id()
		if spell < 0 or spell >= count: continue
		var pairs: PackedInt32Array = desktop.target_allowed_pairs()
		if pairs.is_empty(): continue
		result.append([spell, pairs])
	desktop.target = {}
	if desktop.target_spell_id() != -1 or not desktop.target_allowed_pairs().is_empty(): return []
	print("CX mouse prompts examine=5 script=2 attack=3 withdrawn=0 spells=", result.size())
	return result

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
	# Load the isolated update extension before asking for item art. CX
	# expects the full armor candidate list, including nonresident layers.
	var extension := "res://tools/alloy/alloy.gdextension"
	if not GDExtensionManager.is_extension_loaded(extension):
		if GDExtensionManager.load_extension(extension) != GDExtensionManager.LOAD_STATUS_OK: return false
	if not ClassDB.class_has_integer_constant(&"NwnAlloy", &"CX_ARMOR_CANDIDATES"): return false
	for name in ["baseitems", "cloakmodel", "capart", "parts_robe"]:
		text.publish_table(name, parser.parse(catalog.read_resource(name, 2017).get_string_from_ascii()))
		if not parser.failure.is_empty(): return false
	var players: Variant = JSON.parse_string(FileAccess.get_file_as_string(OS.get_environment("NWNANALOG_SPELL_PLAYERS")))
	if not players is Array: return false
	var artwork := []
	var stock := []
	var ui := {"text":text, "catalog":catalog}
	var trade_art := []
	var inventory_art := []
	for player in players:
		if not player.has("itemButtons"): continue
		for item in player.items:
			var icon: Variant = Bar.item_icon({"text":text, "catalog":catalog}, item, int(player.gender))
			if icon is String:
				push_error(icon)
				return false
			icon.id = int(item.id)
			artwork.append(icon)
		var inventory: Dictionary = player.trade.inventory
		var circle: Dictionary = inventory.owned.items[2]
		for item in player.items + [circle.item.merged({"id":circle.id})]:
			var icon: Variant = Bar.stock_item_icon(ui, item, int(player.gender))
			if icon is String:
				push_error(icon)
				return false
			icon.id = int(item.id)
			icon.base = int(item.baseItem)
			icon.merge(Bar.property_columns(item))
			stock.append(icon)
		for repo in [inventory, inventory.associate, inventory.owned]:
			var gender := int(repo.get("gender", player.gender))
			for row in repo.items:
				var icon: Variant = Bar.item_icon({"text":text, "catalog":catalog}, row.item, gender)
				if icon is String:
					push_error("Inventory %d: %s" % [int(row.id), icon])
					return false
				icon.id = int(row.id)
				icon.title = text.raw(row.item.name)
				inventory_art.append(icon)
		for item in player.trade.items:
			var icon: Variant = Bar.item_icon({"text":text, "catalog":catalog}, item, int(player.gender))
			if icon is String:
				push_error(icon)
				return false
			icon.id = int(item.id)
			icon.title = text.raw(item.name)
			if icon.title.is_empty(): return false
			trade_art.append(icon)
	if artwork.size() != 4 or trade_art.size() != 9: return false
	bar.tradeArt = trade_art
	bar.inventoryArt = inventory_art
	bar.itemArt = artwork
	bar.stockArt = stock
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
	var desktop := preload("res://systems/native_game_desktop.gd").new()
	desktop.rules = rules
	var actions := _target_actions(desktop, labels, count)
	var classes := _spell_classes(desktop, catalog, parser, players)
	desktop.free()
	if actions.is_empty() or classes.is_empty(): return false
	var inventory_words := {}
	for ref in preload("res://tools/alloy/cx_inventory.gd").WORDS:
		var word: Dictionary = text.fetch_reference(ref)
		if not word.get("found", false): return false
		inventory_words[str(ref)] = str(word.text)
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null: return false
	file.store_string(JSON.stringify({"labels": labels, "fields": fields, "spellClasses": classes, "mouseActions": actions, "bar": bar, "featIcons": feat_icons, "inventoryWords": inventory_words,
		"inventoryKeys": preload("res://tools/alloy/cx_inventory.gd").KEYS}))
	file.close()
	print("Installed CX spell rows ", count, " retained=15 current=16")
	return true