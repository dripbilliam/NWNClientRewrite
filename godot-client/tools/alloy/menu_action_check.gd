extends RefCounted

# The installed item has two actual sub-spells. Request its action rows
# through the same on-demand item_slots callback as a shortcut.
const Policy := preload("res://systems/native_data/item_radial.gd")
const Check := preload("res://tools/alloy/quickbar_spell_check.gd")
var policy := Policy.new()
var item := {}
var commands := {}
var serial := 0

func install(catalog, root: String) -> bool:
	var text := preload("res://systems/native_data/talk_text.gd").new()
	if not text.base.open_file(root.path_join("lang/en/data/dialog.tlk")): return false
	var parser := preload("res://systems/native_data/two_da.gd").new()
	for name in ["baseitems", "iprp_spells", "spells"]:
		text.publish_table(name, parser.parse(catalog.get_resource(name, 2017).get_string_from_ascii()))
		if not parser.failure.is_empty(): return false
	policy.rules = Policy.Rules.new()
	policy.rules.text = text
	var sample: Array = Check.CASES[2]
	var raw: Variant = Check.read_item(catalog.get_resource(sample[0], 2025), sample)
	if raw is String: return false
	var prop: Dictionary = raw.PropertiesList[0]
	item = {"baseItem":raw.BaseItem, "properties":[{"type":prop.PropertyName, "subtype":prop.Subtype,
			"costValue":prop.CostValue}]}
	return true

func get_slots(parent: int) -> Array:
	var values: Array
	if parent == 0:
		commands.clear()
		values = policy.powers(item)
	else:
		var creator: Dictionary = commands.get(parent, {})
		if creator.get("action") != "variants": return []
		values = policy.variants(item, creator.index)
	var slots := []
	for action in values:
		serial += 1
		action.submenu = action.action == "variants"
		commands[serial] = action
		slots.append(Policy.menu_slot(action, serial, true, false))
	return slots