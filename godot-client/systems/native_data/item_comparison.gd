extends RefCounted

const Properties = preload("res://systems/native_data/item_property_text.gd")
const Tooltip = preload("res://systems/native_data/item_tooltip.gd")

const RIGHT_HAND = 16
const LEFT_HAND = 32
const HANDS = RIGHT_HAND | LEFT_HAND
const SINGLE_HAND_RANGED_STYLES := [10, 11]
const SHIELD_STYLE := 7

static func build(hovered: Dictionary, hovered_row: Dictionary, equipped: Array, slots: Array, actor: Dictionary, text, actor_id: int) -> Dictionary:
	var tables: Dictionary = text.tables
	var base := Properties.row(tables, "baseitems", int(hovered.get("baseItem", -1)))
	var mask := int(hovered_row.get("slotMask", 0))
	if mask == 0: return {}
	var current_by_slot: Dictionary = {}
	for index in equipped.size():
		current_by_slot[int(equipped[index].slot)] = index
	var main: Dictionary = equipped[current_by_slot[RIGHT_HAND]] if current_by_slot.has(RIGHT_HAND) else {}
	var both_hands := uses_both_hands(base, actor, tables, mask)
	var main_uses_both := uses_both_hands(Properties.row(tables, "baseitems", int(main.get("item", {}).get("baseItem", -1))), actor, tables, RIGHT_HAND)
	var comparison_mask := mask | HANDS if both_hands else mask
	if mask & HANDS != 0 and main_uses_both: comparison_mask |= RIGHT_HAND
	var displaced_offhand := false
	if mask & RIGHT_HAND != 0 and _uses_main_hand_ranged(base):
		# Stock equips these in the right hand even when both hand bits are set.
		# A shield stays equipped. A present offhand weapon is displaced when both slots are occupied.
		comparison_mask &= ~LEFT_HAND
		if not main.is_empty() and int(main.id) != int(hovered_row.entryId) and current_by_slot.has(LEFT_HAND):
			var offhand: Dictionary = equipped[current_by_slot[LEFT_HAND]]
			var offhand_base := Properties.row(tables, "baseitems", int(offhand.item.get("baseItem", -1)))
			displaced_offhand = int(Properties.integer(offhand_base, "WeaponType").value) > 0 \
				and int(Properties.integer(offhand_base, "WeaponWield").value) != SHIELD_STYLE
			if displaced_offhand: comparison_mask |= LEFT_HAND
	var values: Array[Dictionary] = []
	var entries_by_id: Dictionary = {}
	var hovered_id := int(hovered_row.entryId)
	for slot_entry in slots:
		var slot := int(slot_entry.slot)
		if comparison_mask & slot == 0 or not current_by_slot.has(slot): continue
		var source_index: int = current_by_slot[slot]
		var entry: Dictionary = equipped[source_index]
		var id := int(entry.id)
		if id == hovered_id: continue
		var label: String = str(slot_entry.label)
		if slot == RIGHT_HAND and main_uses_both: label = "Both hands"
		if slot == LEFT_HAND and displaced_offhand: label = "Left hand (replaced)"
		if entries_by_id.has(id):
			var retained: Dictionary = entries_by_id[id]
			if retained.slot != "Both hands": retained.slot += " / " + label
			continue
		var item: Dictionary = entry.item
		var detail := {
			"source_index": source_index,
			"slot": label,
			"name": Tooltip.project(item, text, actor_id) if not item.is_empty() else {},
			"details": details(hovered, item, base, text, actor_id),
		}
		var name_text: Variant = detail.name.get("text")
		if not name_text is String or name_text.strip_edges().to_lower() in ["", "<null>"]:
			detail.name = {"text": "Equipped item", "spans": [{"text": "Equipped item"}]}
		values.append(detail)
		entries_by_id[id] = detail
	if values.is_empty(): return {}
	return {"hovered_hand": "Two-handed" if both_hands else "", "equipped": values}

static func _uses_main_hand_ranged(base: Dictionary) -> bool:
	return int(Properties.integer(base, "RangedWeapon").value) != 0 \
		and int(Properties.integer(base, "WeaponWield").value) in SINGLE_HAND_RANGED_STYLES

static func uses_both_hands(base: Dictionary, actor: Dictionary, tables: Dictionary, mask: int) -> bool:
	if mask & RIGHT_HAND == 0: return false
	var weapon_type := Properties.integer(base, "WeaponType")
	if not weapon_type.found or int(weapon_type.value) <= 0: return false
	var ranged := Properties.integer(base, "RangedWeapon")
	var style := Properties.integer(base, "WeaponWield")
	if ranged.found and int(ranged.value) != 0:
		return style.found and int(style.value) not in SINGLE_HAND_RANGED_STYLES
	var size := Properties.integer(base, "WeaponSize")
	var appearance := int(actor.get("appearance", {}).get("appearance", -1))
	var actor_size := Properties.integer(Properties.row(tables, "appearance", appearance), "SIZECATEGORY")
	return size.found and actor_size.found and int(size.value) - int(actor_size.value) == 1

static func identification(item: Dictionary) -> Variant:
	# The wire reader supplies a bit. JSON can carry that bit as a number,
	# while local item records may already contain a Boolean.
	var value: Variant = item.get("identified")
	if value is bool: return value
	if value is int or value is float:
		if value == 0: return false
		if value == 1: return true
	return null

static func details(hovered: Dictionary, equipped: Dictionary, hovered_base: Dictionary, text, actor_id: int) -> Dictionary:
	var left: Array[String] = []
	var right: Array[String] = []
	var note := ""
	var hovered_identified: Variant = identification(hovered)
	var equipped_identified: Variant = identification(equipped)
	if hovered_identified == null or equipped_identified == null:
		return {"hovered":left, "equipped":right, "note":"Comparison data unavailable"}
	if not bool(hovered_identified) or not bool(equipped_identified):
		return {"hovered":left, "equipped":right, "note":"Unidentified item properties are hidden"}

	var equipped_base := Properties.row(text.tables, "baseitems", int(equipped.get("baseItem", -1)))
	var new_damage := damage(hovered_base)
	var old_damage := damage(equipped_base)
	if not new_damage.is_empty(): left.append("Base damage: " + new_damage)
	if not old_damage.is_empty(): right.append("Base damage: " + old_damage)
	var new_properties := public_properties(hovered, text, actor_id)
	var old_properties := public_properties(equipped, text, actor_id)
	if new_properties.complete and old_properties.complete:
		append_properties(left, new_properties.values, old_properties.values, true)
		append_properties(right, old_properties.values, new_properties.values, true)
		if new_properties.values == old_properties.values: note = "Special properties match"
	else:
		append_properties(left, new_properties.values, {}, false)
		append_properties(right, old_properties.values, {}, false)
		if not hovered.get("comparison_examined", false) and not equipped.get("comparison_examined", false):
			note = "Examine both items for full properties."
		elif not hovered.get("comparison_examined", false):
			note = "Examine the hovered item for its full properties."
		elif not equipped.get("comparison_examined", false):
			note = "Examine the equipped item for its full properties."
		else:
			note = "Some property details are unavailable."
	return {"hovered":left, "equipped":right, "note":note}

static func damage(base: Dictionary) -> String:
	var kind := Properties.integer(base, "WeaponType")
	var dice := Properties.integer(base, "NumDice")
	var sides := Properties.integer(base, "DieToRoll")
	if not kind.found or int(kind.value) <= 0 or not dice.found or not sides.found or int(dice.value) <= 0 or int(sides.value) <= 0: return ""
	return "%dd%d" % [dice.value, sides.value]

static func public_properties(item: Dictionary, text, actor_id: int) -> Dictionary:
	var values: Dictionary = {}
	var properties: Variant = item.get("properties")
	if not properties is Array: return {"values":values, "complete":false}
	var complete := bool(item.get("comparison_examined", false))
	for property in properties:
		if not property is Dictionary or not property.has("type"):
			complete = false
			continue
		var info := Properties.specification(property, text.tables)
		var title := Properties.label(info.definition, "GameStrRef", text, actor_id)
		if title.is_empty():
			complete = false
			continue
		complete = complete and not info.incomplete
		var description: Array[String] = [title]
		var key: Array = [int(property.type)]
		for part in [[info.subtype, "subtype"], [info.cost, "costValue"], [info.param, "uses"]]:
			if str(part[0]).is_empty(): continue
			if not property.has(part[1]):
				complete = false
				continue
			var index := int(property[part[1]])
			var label := Properties.label(Properties.row(text.tables, part[0], index), "Name", text, actor_id)
			if label.is_empty():
				complete = false
				continue
			key.append([part[1], index])
			description.append(label)
		var signature := str(key)
		if not values.has(signature): values[signature] = {"count":0, "description":" ".join(description)}
		values[signature].count += 1
	return {"values":values, "complete":complete}

static func append_properties(lines: Array[String], values: Dictionary, other: Dictionary, compare: bool) -> void:
	var extra := 0
	var shown := 0
	for key in values:
		var difference := int(values[key].count) - int(other.get(key, {}).get("count", 0))
		if difference <= 0: continue
		if shown >= 3:
			extra += difference
			continue
		var label := str(values[key].description)
		lines.append(("Only here: " if compare else "") + (("%d × " % difference) if difference > 1 else "") + label)
		shown += 1
	if extra > 0: lines.append(("%d more differing properties" if compare else "%d more disclosed properties") % extra)
