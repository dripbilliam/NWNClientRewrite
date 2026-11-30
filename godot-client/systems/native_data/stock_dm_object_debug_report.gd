extends RefCounted

const DIVIDER := "******************"
const HEADING_COLOR := "#ffff01"
const LABEL_COLOR := "#ffffff"
const VALUE_COLOR := "#01ffff"
const EQUIPMENT := ["Head", "Chest", "Boots", "Arms", "RightHand", "LeftHand", "Cloak", "RightRing", "LeftRing", "Neck", "Belt", "Arrows", "Bullets", "Bolts", "CWeapon1", "CWeapon2", "CWeapon3", "CArmor"]

static func _divider() -> Dictionary:
	return {"text":DIVIDER,"spans":[{"text":DIVIDER,"color":HEADING_COLOR}]}

static func _line(fragments: Array[String]) -> Dictionary:
	var spans: Array[Dictionary] = []
	for index in fragments.size():
		spans.append({"text":fragments[index],"color":VALUE_COLOR if index % 2 else LABEL_COLOR})
	return {"text":"".join(fragments), "spans":spans}

static func _integer(value: Variant, low: int, high: int) -> bool:
	return (value is int or value is float) and value >= low and value <= high and value == int(value)

static func _resolved_name(reply: Dictionary, resolve_name: Callable) -> Variant:
	return resolve_name.call(reply.name) if reply.get("name") is Dictionary and resolve_name.is_valid() else null

static func _owns_live(reply: Dictionary, owner: Dictionary, object_type: int) -> bool:
	return _integer(reply.get("targetId"), 0, 4294967295) and owner.get("id") == reply.targetId and owner.get("objectType") == object_type and not owner.get("replicationRemoved", false) and not owner.get("destroyed", false)

# Invoke only after the attached session, area and physical object lease has
# admitted this reply. The text owner resolves the same localized Name used
# by ordinary labels before the value is added as a literal chat span.
static func trigger(reply: Dictionary, resolve_name: Callable) -> Array[Dictionary]:
	if reply.get("kind") != "dm-trigger-debug-info" or not reply.get("tag") is String:
		return []
	var name: Variant = _resolved_name(reply, resolve_name)
	if not name is String:
		return []
	return [_divider(), _line(["Name: ", name, "    Tag: ", reply.tag]), _divider()]

# Appearance is the selected object's current installed 2DA Label. A known
# empty label is valid. The absence of a current owner or unresolved tables
# does not authorize a report with manufactured fields.
static func environment(reply: Dictionary, owner: Dictionary, appearance_label: Variant, resolve_name: Callable) -> Array[Dictionary]:
	var kind: Variant = reply.get("kind")
	if kind != "dm-door-debug-info" and kind != "dm-placeable-debug-info":
		return []
	var is_door: bool = kind == "dm-door-debug-info"
	if not _owns_live(reply, owner, 10 if is_door else 9) or not appearance_label is String:
		return []
	for field in ["tag", "templateResRef", "faction"]:
		if not reply.get(field) is String:
			return []
	if is_door and not reply.get("keyTag") is String:
		return []
	for field in ["hardness", "fortitudeSave", "reflexSave", "willSave"]:
		if not _integer(reply.get(field), 0, 255):
			return []
	if not _integer(reply.get("hitPoints"), -32768, 32767):
		return []
	var name: Variant = _resolved_name(reply, resolve_name)
	if not name is String:
		return []
	var rows: Array[Dictionary] = [
		_divider(),
		_line(["Name: ", name, "    Tag: ", reply.tag, "    Appearance: ", appearance_label]),
		_line(["Hardness: ", str(int(reply.hardness)), "    HP: ", str(int(reply.hitPoints))]),
		_line(["FortitudeSave: ", str(int(reply.fortitudeSave)), "    ReflexSave: ", str(int(reply.reflexSave)), "    WillSave: ", str(int(reply.willSave))]),
		_line(["TemplateResRef: ", reply.templateResRef]),
		_line(["Faction: ", reply.faction]),
	]
	if is_door:
		rows.append(_line(["Key Tag: ", reply.keyTag]))
	rows.append(_divider())
	return rows

static func _item_property_rows(rows: Array[Dictionary], title: String, types: Array, resolve_property: Callable) -> bool:
	rows.append(_line([title, str(types.size())]))
	for value in types:
		if not _integer(value, 0, 65535):
			return false
		var label: Variant = resolve_property.call(int(value))
		if not label is String:
			return false
		rows.append(_line(["    ", label]))
	return true

# The stock report leaves Weight blank. The authoritative wire fields are Tag
# and passive types. Name, stored AC, and active types come from the selected
# live item; BaseType and property labels come from installed rules and TLK.
static func item(reply: Dictionary, owner: Dictionary, presentation: Dictionary, resolve_property: Callable) -> Array[Dictionary]:
	if reply.get("kind") != "dm-item-debug-info" or not _owns_live(reply, owner, 6) or not resolve_property.is_valid():
		return []
	if not reply.get("tag") is String or not reply.get("passivePropertyTypes") is Array or not presentation.get("activePropertyTypes") is Array:
		return []
	if not presentation.get("name") is String or not presentation.get("baseType") is String or not _integer(presentation.get("armorClass"), -2147483648, 2147483647):
		return []
	var rows: Array[Dictionary] = [
		_divider(),
		_line(["Name: ", presentation.name, "    Tag: ", reply.tag, "    BaseType: ", presentation.baseType]),
		_line(["Weight: ", "", "    AC: ", str(int(presentation.armorClass))]),
	]
	if not _item_property_rows(rows, "ActiveProperties: ", presentation.activePropertyTypes, resolve_property):
		return []
	if not _item_property_rows(rows, "PassiveProperties: ", reply.passivePropertyTypes, resolve_property):
		return []
	rows.append(_divider())
	return rows

static func _source_decimal(value: Variant) -> Variant:
	if not (value is int or value is float):
		return null
	var bytes := PackedFloat32Array([float(value)]).to_byte_array()
	var source: float = bytes.decode_float(0)
	if not is_finite(source):
		return null
	var absolute := absf(source)
	if absolute >= 90071992547409.0:
		return "%.2f" % source
	# The stock CRT opts into half-away-from-zero rounding. All f32 inputs
	# multiplied by 100 within this range are exact in Godot's f64 arithmetic.
	var hundredths := roundi(absolute * 100.0)
	return "%s%d.%02d" % ["-" if bytes[3] & 128 else "", floori(float(hundredths) / 100.0), hundredths % 100]

static func _spell_rows(rows: Array[Dictionary], title: String, books: Array, section: String) -> bool:
	rows.append(_line([title]))
	for book in books:
		if not book is Dictionary or not book.get("name") is String or not book.get("memorizes") is bool:
			return false
		if section == "memorized" and not book.memorizes:
			continue
		if not book.get(section) is Array:
			return false
		rows.append(_line(["    Class: ", book.name]))
		var previous := -1
		for level in book[section]:
			if not level is Dictionary or not _integer(level.get("level"), previous + 1, 9) or not level.get("names") is Array or level.names.is_empty():
				return false
			previous = int(level.level)
			rows.append(_line(["        Level: " + str(previous)]))
			if section == "known" and not book.memorizes:
				if not _integer(level.get("usesLeft"), 0, 255):
					return false
				rows.append(_line(["        SpellsPerDayLeft: ", str(int(level.usesLeft))]))
			for name in level.names:
				if not name is String:
					return false
				rows.append(_line(["            ", name]))
	return true

static func _creature_line(fields: Dictionary, columns: Array) -> Dictionary:
	var fragments: Array[String] = []
	for column in columns:
		if fields.has(column[0]):
			fragments.append(("" if fragments.is_empty() else "    ") + column[1])
			fragments.append(fields[column[0]])
	return _line(fragments)

# The full report requires all the original owners. The received-only report
# keeps the same labels and order for each separately verified field.
static func creature(reply: Dictionary, owner: Dictionary, presentation: Dictionary, partial: bool = false) -> Array[Dictionary]:
	if reply.get("kind") != "dm-creature-debug-info" or not _owns_live(reply, owner, 5):
		return []
	for key in ["firstName", "lastName", "displayName", "appearance", "race", "classLabel", "areaName"]:
		if (not partial or presentation.has(key)) and not presentation.get(key) is String:
			return []
	if (not partial or presentation.has("position")) and (not presentation.get("position") is Array or presentation.position.size() != 3):
		return []
	if (not partial or presentation.has("spellbooks")) and not presentation.get("spellbooks") is Array:
		return []
	for field in ["tag", "conversation", "faction", "areaTag"]:
		if not reply.get(field) is String:
			return []
	if not reply.get("equippedItems") is Array or not reply.get("repositoryItems") is Array:
		return []
	for field in ["hitPoints", "maxHitPoints", "armorClass"]:
		if not _integer(reply.get(field), -32768, 32767):
			return []
	if not _integer(reply.get("aiLevel"), -2147483648, 2147483647):
		return []
	var fields := presentation.duplicate(false)
	fields.tag = reply.tag
	fields.areaTag = reply.areaTag
	if presentation.has("position"):
		var position: Array[String] = []
		for component in presentation.position:
			var coordinate: Variant = _source_decimal(component)
			if not coordinate is String:
				return []
			position.append(coordinate)
		fields.positionText = ", ".join(position)
	var challenge: Variant = _source_decimal(reply.get("challengeRating"))
	if not challenge is String:
		return []
	var rows: Array[Dictionary] = [
		_divider(),
		_creature_line(fields, [["firstName","FirstName: "],["lastName","LastName: "],["displayName","DisplayName: "],["tag","Tag: "]]),
		_line(["Conversation File: ", reply.conversation]),
	]
	if fields.has("appearance") or fields.has("race") or fields.has("classLabel"):
		rows.append(_creature_line(fields, [["appearance","Appearance: "],["race","Race: "],["classLabel","Class: "]]))
	rows.append(_line(["Faction: ", reply.faction, "    AI Level: ", str(int(reply.aiLevel))]))
	rows.append(_line(["CurrentHP: ", str(int(reply.hitPoints)), "    MaxHP: ", str(int(reply.maxHitPoints)), "    AC: ", str(int(reply.armorClass))]))
	rows.append(_creature_line(fields, [["areaName","Area Name: "],["areaTag","Area Tag: "],["positionText","Pos: "]]))
	rows.append(_line(["EquippedItems: ", str(reply.equippedItems.size())]))
	var previous := -1
	for entry in reply.equippedItems:
		if not entry is Dictionary or not _integer(entry.get("slot"), previous + 1, EQUIPMENT.size() - 1) or not entry.get("name") is String:
			return []
		previous = int(entry.slot)
		rows.append(_line(["    " + EQUIPMENT[previous] + ": ", entry.name]))
	rows.append(_line(["RepositoryItems: ", str(reply.repositoryItems.size())]))
	for name in reply.repositoryItems:
		if not name is String:
			return []
		rows.append(_line(["    ", name]))
	if presentation.has("spellbooks"):
		if not _spell_rows(rows, "KnownSpells: ", presentation.spellbooks, "known"):
			return []
		if not _spell_rows(rows, "MemorizedSpells: ", presentation.spellbooks, "memorized"):
			return []
	rows.append(_line(["ChallengeRating: ", challenge]))
	rows.append(_divider())
	return rows
