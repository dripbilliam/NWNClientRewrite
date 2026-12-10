extends RefCounted

const Rules = preload("res://systems/native_data/game_ui_rules.gd")
const Cursor = preload("res://systems/native_data/mouse_cursor.gd")
const PAGE_WIDTH := 7
const MAX_LAYOUT_SPELLS := 64
const MAX_LAYOUTS := 12
const TARGETS := [[5, true, "Self"], [5, false, "Creatures"], [2, false, "Ground"],
	[6, false, "Items"], [10, false, "Doors"], [9, false, "Placeables"], [7, false, "Transitions"]]

static func row_key(class_id: int, level: int, spell: int, meta: int, domain: int) -> String:
	return "%d:%d:%d:%d:%d" % [class_id, level, spell, meta, domain]

static func menus(actor: Dictionary, rules, spell_rules) -> Dictionary:
	var result: Dictionary = {}
	if spell_rules.override_active(actor):
		for option: Dictionary in spell_rules.root({"actor":actor, "owned":rules.feats(actor)}):
			var binding: Dictionary = option.binding
			var id := int(binding.intParam)
			var key := row_key(-1, 0, id, 0, 0)
			result[key] = describe(actor, rules, spell_rules, key, binding, 0, "Granted spell", [])
		return result
	var classes: Array = spell_rules.classes(actor)
	var feats: Array = rules.feats(actor)
	for index in mini(8, classes.size()):
		var cls: Dictionary = spell_rules.class_row(actor, index)
		if spell_rules.number(cls, "SpellCaster") == 0: continue
		var class_id := int(classes[index].id)
		var variants: Array = [0]
		if spell_rules.number(cls, "MemorizesSpells") == 0:
			for meta in spell_rules.META:
				if feats.has(meta[2]): variants.append(int(meta[1]))
		var name: String = rules.title("classes", class_id)
		for level in 10:
			for mask: int in variants:
				for source: Dictionary in spell_rules.pool(actor, index, mask, level):
					var id := int(source.spellId)
					if id < 0 or rules.row("spells", id).is_empty(): continue
					var meta := int(source.metamagic)
					var domain := int(source.domainLevel)
					var key := row_key(class_id, level, id, meta, domain)
					if result.has(key): continue
					var binding := {"type":2, "intParam":id, "classIndex":index, "metamagic":meta, "domainLevel":domain}
					result[key] = describe(actor, rules, spell_rules, key, binding, level, name, [])
	return result

static func describe(actor: Dictionary, rules, spell_rules, key: String, binding: Dictionary,
		level: int, class_label: String, ancestors: Array) -> Dictionary:
	var id := int(binding.intParam)
	var children: Array[Dictionary] = []
	if ancestors.size() < 16:
		for child: int in rules.spell_children(id, ancestors):
			children.append(describe(actor, rules, spell_rules, key, binding.merged({"intParam":child}, true),
				level, class_label, ancestors+[id]))
	var actual: Dictionary = spell_rules.shortcut(actor, binding)
	var uses: Variant = actual.uses
	var available := bool(actual.enabled)
	if not children.is_empty(): available = children.any(func(row: Dictionary) -> bool: return bool(row.available))
	var mask := Rules.number(Rules.cell(rules.row("spells", id), "TargetType"), 0)
	var text: String = rules.title("spells", id)
	var meta := int(binding.metamagic)
	if meta != 0: text += " (%s)" % {1:"Empower", 2:"Extend", 4:"Maximize", 8:"Quicken", 16:"Silent", 32:"Still"}.get(meta, str(meta))
	if int(binding.domainLevel) != 0: text += " (domain)"
	return {"key":key, "spellId":id, "binding":actual.binding, "level":level, "className":class_label,
		"label":text, "icon":rules.icon("spells", id), "uses":uses, "available":available,
		"children":children, "targetMask":mask}

static func compatible_types(row: Dictionary) -> String:
	if row.is_empty(): return ""
	var accepted: PackedStringArray = []
	for target: Array in TARGETS:
		if Cursor.target(row.binding, int(target[0]), bool(target[1]), int(row.targetMask)).valid:
			accepted.append(str(target[2]))
	return ", ".join(accepted)

static func entry(rows: Dictionary, slot: Dictionary) -> Dictionary:
	return find_variant(rows.get(str(slot.get("key", "")), {}), int(slot.get("spellId", -1)))

static func find_variant(row: Dictionary, id: int) -> Dictionary:
	if row.is_empty(): return {}
	if int(row.spellId) == id: return row
	for child: Dictionary in row.children:
		var match_row := find_variant(child, id)
		if not match_row.is_empty(): return match_row
	return {}

static func slot(row: Dictionary) -> Dictionary:
	return {"key":str(row.key), "spellId":int(row.spellId), "label":str(row.label)}

static func ready_label(row: Dictionary) -> String:
	var uses := str(row.uses)
	return "Ready" if uses=="*" else "Spontaneous" if uses=="S" else uses+" left"

static func normalize_layout(value: Variant) -> Array[Dictionary]:
	var clean: Array[Dictionary] = []
	if not value is Array: return clean
	for slot: Variant in value.slice(0, MAX_LAYOUT_SPELLS):
		if slot is Dictionary and slot.get("key") is String and slot.key.length()<=64 and slot.get("spellId") is int and slot.spellId>=0:
			clean.append({"key":slot.key, "spellId":slot.spellId, "label":str(slot.get("label", "")).left(80)})
	return clean
