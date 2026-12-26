extends RefCounted

# Check the installed blueprints directly. They never become live game objects.
const BACKEND := &"NwnAlloy"
const Gff := preload("res://systems/native_data/gff_document.gd")
const Icons := preload("res://tools/alloy/quickbar_icons.gd")
const NO_CHILD := 0xff << 16
const CASES := [
	["nw_it_mring003", 52, 151, [[NO_CHILD, "is_Invisib"], [0, "is_Invisib"], [NO_CHILD | 1, ""], [NO_CHILD | 255, ""]]],
	["nw_it_mpotion003", 49, 63, [[NO_CHILD, ""]]],
	["x0_it_mthnmisc09", 79, 286, [[NO_CHILD, "is_ProtCircl"], [0, "is_CircEvil"], [1 << 16, "is_CircGood"], [2 << 16, ""]]],
]

static func read_item(raw: Variant, sample: Array) -> Variant:
	var name: String = sample[0]
	if not raw is PackedByteArray: return "Missing installed " + name + ".uti"
	var gff := Gff.new()
	var doc := gff.parse(raw, "UTI ")
	if doc.is_empty(): return name + ": " + gff.failure
	var item: Dictionary = doc.root
	var list: Array = item.get("PropertiesList", [])
	if item.get("BaseItem") != sample[1] or list.size() != 1 or list[0].get("PropertyName") != 15 \
			or list[0].get("Subtype") != sample[2] or list[0].get("ChanceAppear") != 100:
		return "Unexpected installed item spell in " + name
	return item

static func run(desktop, generation: int, owner: int, view: int, proof: Dictionary) -> String:
	var error := Icons.custom_spell_tables(desktop, generation, owner, view)
	if not error.is_empty(): return error
	var checks := []
	for sample in CASES:
		var name: String = sample[0]
		var item: Variant = read_item(desktop.owner_ui.catalog.resource_bytes(name, 2025), sample)
		if item is String: return item
		var list: Array = item.PropertiesList
		for query in sample[3]:
			error = ClassDB.class_call_static(BACKEND, &"check_cx_bar_spell",
					generation, owner, view, item.BaseItem, list[0].PropertyName, list[0].Subtype, query[0], query[1])
			if not error.is_empty(): return "%s (%d): %s" % [name, query[0], error]
			checks.append({"resource":name, "subtype":list[0].Subtype, "param":query[0], "icon":query[1]})
	proof.itemSpells = checks
	return ""
