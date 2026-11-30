extends RefCounted

const Report := preload("res://systems/native_data/stock_dm_object_debug_report.gd")

static func _integer(value: Variant, low: int, high: int) -> bool:
	return (value is int or value is float) and value >= low and value <= high and value == int(value)

static func _column(table: Dictionary, wanted: String) -> String:
	for column in table.get("columns", []):
		if column is String and column.to_lower() == wanted.to_lower():
			return column
	return ""

static func _row(table: Dictionary, index: int) -> Dictionary:
	var rows: Variant = table.get("orderedRows")
	if not rows is Array or index < 0 or index >= rows.size() or not rows[index] is Dictionary:
		return {}
	return rows[index]

static func _localized(name: Dictionary, talk: RefCounted) -> Variant:
	if name.get("text") is String:
		return name.text
	if not _integer(name.get("strRef"), 0, 4294967295) or not _integer(name.get("gender"), 0, 1):
		return null
	if int(name.strRef) == 4294967295:
		return ""
	var result: Dictionary = talk.fetch_reference(int(name.strRef), int(name.gender))
	return result.text if result.get("found", false) and result.get("text") is String else null

static func _rule_text(table: Dictionary, index: int, wanted: String, talk: RefCounted) -> Variant:
	var column := _column(table, wanted)
	if column.is_empty():
		return null
	var value: Variant = _row(table, index).get(column)
	if value is String and value.is_valid_int():
		value = int(value)
	if not _integer(value, 0, 4294967295):
		return null
	return _localized({"strRef":int(value),"gender":0}, talk)

# The caller owns session/reply admission. Trigger has both its display
# fields on the wire and needs no additional resource or current actor lookup.
static func trigger(reply: Dictionary, talk: RefCounted) -> Array[Dictionary]:
	if not is_instance_valid(talk):
		return []
	return Report.trigger(reply, _localized.bind(talk))

static func environment(reply: Dictionary, owner: Dictionary, object_stream: Node, talk: RefCounted) -> Array[Dictionary]:
	if not is_instance_valid(object_stream) or object_stream.get("closed") == true:
		return []
	var tables: Variant = object_stream.get("tables")
	if not tables is Dictionary:
		return []
	var name := "doortypes" if reply.get("kind") == "dm-door-debug-info" else "placeables"
	return environment_rules(reply, owner, object_stream.get("area_id"), talk, tables.get(name, {}))

static func environment_rules(reply: Dictionary, owner: Dictionary, area: Variant,
		talk: RefCounted, table: Dictionary) -> Array[Dictionary]:
	if not is_instance_valid(talk) or not _integer(area, 0, 4294967295) or owner.get("areaId") != area:
		return []
	var state: Variant = owner.get("replicated", {})
	var fixed: Variant = owner.get("staticState", {})
	if not state is Dictionary or not fixed is Dictionary:
		return []
	var is_door: bool = reply.get("kind") == "dm-door-debug-info"
	var row_index: Variant = state.get("doorType") if is_door else state.get("appearance", fixed.get("appearance"))
	if not _integer(row_index, 0, 4294967295 if is_door else 65535):
		return []
	var column := _column(table, "Label")
	if column.is_empty():
		return []
	# This uses DoorTypes even for a generic door. The normal model selector
	# separately switches to GenericDoors when its DoorType is zero.
	var row := _row(table, int(row_index))
	var label: Variant = row.get(column)
	if not label is String or label == "****":
		return []
	return Report.environment(reply, owner, label, _localized.bind(talk))

static func item(reply: Dictionary, owner: Dictionary, talk: RefCounted, item_properties: Dictionary) -> Array[Dictionary]:
	if not is_instance_valid(talk) or _column(item_properties, "STRINGREF").is_empty():
		return []
	var source: Variant = owner.get("item")
	if not source is Dictionary or not _integer(source.get("baseItem"), 0, 4294967295) or not source.get("properties") is Array:
		return []
	var name: Variant = source.get("name")
	# The original returns its retained CExoString here. A literal already
	# preserved by ordinary A/G receipt is equivalent without re-resolving a
	# potentially changed TLK descriptor at inspection time.
	if not name is Dictionary or not name.get("text") is String:
		return []
	var base_items: Variant = talk.tables.get("baseitems")
	if not base_items is Dictionary:
		return []
	var base_type: Variant = _rule_text(base_items, int(source.baseItem), "Name", talk)
	if not base_type is String:
		return []
	var armor_class: Variant = source.get("field35c", null if int(source.baseItem) == 16 else 0)
	if not _integer(armor_class, -32768, 32767):
		return []
	var active: Array = []
	for property in source.properties:
		if not property is Dictionary or not _integer(property.get("type"), 0, 65535):
			return []
		active.append(int(property.type))
	var presentation := {"name":name.text,"baseType":base_type,"armorClass":armor_class,"activePropertyTypes":active}
	return Report.item(reply, owner, presentation, func(index: int):return _rule_text(item_properties, index, "STRINGREF", talk))


# The stock report reads the retained first, last and raw override slots.
# The actor-name owner's composed display name is a different value.
static func _stored_component(receipt: Dictionary, key: String) -> Variant:
	var part: Variant = receipt.get(key)
	return part.text if part is Dictionary and part.get("known") == true and part.get("text") is String else null

# Creates a source-backed Creature presentation candidate. The caller must
# admit the scoped reply and acquire the actor's current NWN-axis position.
# Values absent from this result still need their original local owner.
static func creature_fields(reply: Dictionary, owner: Dictionary, area: Dictionary, position: Variant,
		stored_name: Dictionary, talk: RefCounted, appearances: Dictionary) -> Dictionary:
	if reply.get("kind") != "dm-creature-debug-info" or owner.get("objectType") != 5 or not is_instance_valid(talk):
		return {}
	var target: Variant = reply.get("targetId")
	var area_id: Variant = reply.get("areaId")
	var generation: Variant = reply.get("areaGeneration")
	var lifetime: Variant = reply.get("targetLifetime")
	if not _integer(target, 0, 4294967295) or not _integer(area_id, 0, 4294967295) or not _integer(generation, 1, 9007199254740991) or not _integer(lifetime, 1, 9007199254740991):
		return {}
	if owner.get("id") != target or owner.get("areaId") != area_id or owner.get("clientKnownLifetime") != lifetime or area.get("id") != area_id:
		return {}
	if owner.get("replicationRemoved", false) or owner.get("destroyed", false):
		return {}

	var fields := {}
	var area_name: Variant = area.get("name")
	if area_name is Dictionary:
		var resolved: Variant = _localized(area_name, talk)
		if resolved is String:
			fields.areaName = resolved
	if position is Vector3 and position.is_finite():
		fields.position = [position.x, position.y, position.z]

	var appearance: Variant = owner.get("appearance")
	var index: Variant = appearance.get("appearance") if appearance is Dictionary else null
	if _integer(index, 0, 65535):
		var label: Variant = _row(appearances, int(index)).get(_column(appearances, "LABEL"))
		if label is String and label != "****":
			fields.appearance = label
	var replicated: Variant = owner.get("replicated")
	var stats: Variant = replicated.get("stats") if replicated is Dictionary else null
	# The base-race branch uses a different native rules record. Only the
	# explicit current stored subrace can supply this field here.
	if stats is Dictionary and stats.get("fieldD28") is String and not stats.fieldD28.is_empty():
		fields.race = stats.fieldD28

	var witness: Variant = stored_name.get("witness")
	var scope: Variant = stored_name.get("scope")
	var native_lifetime: Variant = owner.get("nativeLifetime")
	if stored_name.get("ready") == true and _integer(native_lifetime, 1, 9007199254740991) and witness == [target, native_lifetime, lifetime] \
			and scope is Array and scope.size() == 3 and scope[1] == generation and scope[2] == area_id:
		for pair in [["firstName","first"],["lastName","last"],["displayName","override"]]:
			var value: Variant = _stored_component(stored_name, pair[1])
			if value is String:
				fields[pair[0]] = value

	var missing: Array[String] = []
	for field in ["firstName","lastName","displayName","appearance","race","classLabel","areaName","position","spellbooks"]:
		if not fields.has(field):
			missing.append(field)
	var projected_reply := reply.duplicate(false)
	if projected_reply.get("challengeRating") == 0 and projected_reply.get("challengeRatingNegativeZero") == true:
		projected_reply.challengeRating = PackedByteArray([0,0,0,128]).decode_float(0)
	return {"fields":fields,"missing":missing,"reply":projected_reply}


static func creature(reply: Dictionary, owner: Dictionary, area: Dictionary, position: Variant,
		stored_name: Dictionary, talk: RefCounted, appearances: Dictionary) -> Array[Dictionary]:
	var projected := creature_fields(reply, owner, area, position, stored_name, talk, appearances)
	if projected.is_empty():
		return []
	return Report.creature(projected.reply, owner, projected.fields, true)
