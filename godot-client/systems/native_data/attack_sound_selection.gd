extends RefCounted
# CNWCCreature::PlayAttackSound (0x140805d20), following the reviewed
# src/client_attack_sound.js provider. The audio owner schedules the results.
const PhysicalTable = preload("res://systems/native_data/creation_feat_tables.gd")
const Rows = preload("res://systems/native_data/ruleset_cache.gd")
const WEAPON_COLUMNS := {
	200: "WeapTypeL", 263: "WeapTypeL", 201: "WeapTypeR", 264: "WeapTypeR",
	202: "WeapTypeS", 265: "WeapTypeS", 204: "WeapTypeClsLw", 203: "WeapTypeClsH", 205: "WeapTypeRch",
}
const PARRY_ANIMATIONS := [206, 207, 208, 262]
static var _decimal := RegEx.create_from_string("^\\s*[+-]?\\d+")
static var _hex := RegEx.create_from_string("^0[xX][0-9a-fA-F]+")

static func select(actor: Dictionary, target: Dictionary, record: Dictionary, phase: int,
		source_animation: int, target_animation: int, tables: Dictionary, random: Callable,
		armor_override: String = "") -> Array[Dictionary]:
	var output: Array[Dictionary] = []
	if actor.is_empty() or record.is_empty() or target.is_empty() or not random.is_valid():
		return output
	var result := int(record.get("result", 0)) & 255
	var ranged := (int(record.get("ranged", 0)) & 0xffffffff) == 1
	var parry := (target_animation & 65535) in PARRY_ANIMATIONS
	if phase == 1:
		if ranged or (not (result < 11 and ((0x4ab >> result) & 1) != 0) and not parry):
			_miss(output, actor, record, tables, random)
		return output
	if ranged:
		_miss(output, actor, record, tables, random)
		return output
	var source_sound: Variant = _appearance_sound(actor, tables)
	if source_sound == null or not tables.has("appearancesndset"):
		return output
	var appearance_sounds: Dictionary = tables.appearancesndset
	var column: String = WEAPON_COLUMNS.get(source_animation & 65535, "WeapTypeL")
	var weapon: Variant = _integer(appearance_sounds, source_sound, column).value
	if weapon == 0:
		weapon = _material(actor, record, weapon, tables)
	if weapon == null:
		return output
	if weapon == 19 and result != 4:
		if not _sound(output, tables, weapon, "Miss" + str(int(random.call()) % 2)):
			return output
	if result in [3, 10]:
		if not _sound(output, tables, weapon, "Critical0"):
			return output
	if result in [2, 4] and parry:
		_sound(output, tables, weapon, "Parry0")
		return output
	var armor: Variant = _armor(output, target, tables, armor_override)
	if armor != null:
		_sound(output, tables, weapon, str(armor) + str(int(random.call()) % 2))
	return output

static func _miss(output: Array[Dictionary], actor: Dictionary, record: Dictionary, tables: Dictionary, random: Callable) -> void:
	var appearance_index: Variant = _appearance_sound(actor, tables)
	if appearance_index == null or not tables.has("appearancesndset"):
		return
	var index := _integer(tables.appearancesndset, appearance_index, "MissIndex")
	var row: Variant = index.value if index.found else _material(actor, record, index.value, tables)
	if row == null:
		return
	var column := "Miss" + str(int(random.call()) % 2)
	var quarter := (int(record.get("duration", 0)) & 65535) >> 2
	var draw := int(random.call())
	if quarter > 0:
		_sound(output, tables, row, column, quarter + draw % quarter)

static func _sound(output: Array[Dictionary], tables: Dictionary, row: int, column: String, delay: int = 0) -> bool:
	if not tables.has("weaponsounds"):
		return false
	output.append({"resRef": _string(tables.weaponsounds, row, column).value, "delay": delay})
	return true

static func _armor(output: Array[Dictionary], target: Dictionary, tables: Dictionary, armor_override: String) -> Variant:
	match int(target.get("objectType", 0)):
		5:
			if not armor_override.is_empty():
				return armor_override
			var source_sound: Variant = _appearance_sound(target, tables)
			if source_sound == null or not tables.has("appearancesndset"):
				return null
			var appearance_sounds: Dictionary = tables.appearancesndset
			var custom := _string(appearance_sounds, source_sound, "Custom")
			if custom.found:
				output.append({"resRef": custom.value, "delay": 0})
				return null
			var armor: String = _string(appearance_sounds, source_sound, "ArmorType").value
			if not armor.is_empty():
				return armor
			var chest := _equipped(target, 2)
			var armor_index: Variant = 0 if chest.is_empty() else chest.get("field35c")
			if not _whole(armor_index) or not tables.has("defaultacsounds"):
				return null
			return _string(tables.defaultacsounds, int(armor_index), "ArmorType").value
		9:
			if not tables.has("placeables") or not tables.has("placeableobjsnds"):
				return null
			var appearance: Variant = _appearance_id(target)
			if not _whole(appearance):
				return null
			var sound_type := _integer(tables.placeables, int(appearance), "SoundAppType")
			return _string(tables.placeableobjsnds, sound_type.value, "ArmorType").value
		10:
			var door: Variant = _object_field(target, "doorType")
			if not _whole(door):
				return null
			var table := "genericdoors" if door == 0 else "doortypes"
			var row: Variant = _object_field(target, "genericType") if door == 0 else door
			if not _whole(row) or not tables.has(table) or not tables.has("placeableobjsnds"):
				return null
			var sound_type := _integer(tables[table], int(row), "SoundAppType")
			return _string(tables.placeableobjsnds, sound_type.value, "ArmorType").value
	return ""

static func _appearance_sound(object: Dictionary, tables: Dictionary) -> Variant:
	if not tables.has("appearance"):
		return null
	var appearance: Variant = _appearance_id(object)
	return _integer(tables.appearance, int(appearance), "SoundAppType").value if _whole(appearance) else null

static func _appearance_id(object: Dictionary) -> Variant:
	if int(object.get("objectType", 0)) == 5:
		return object.get("appearance", {}).get("appearance")
	var appearance: Variant = object.get("replicated", {}).get("appearance")
	if appearance == null:
		var fixed: Variant = object.get("staticState")
		if fixed is Dictionary:
			appearance = fixed.get("appearance")
	return appearance if appearance != null else object.get("lightState", {}).get("appearance")

static func _object_field(object: Dictionary, field: String) -> Variant:
	var received: Variant = object.get("replicated", {}).get(field)
	if received != null:
		return received
	var fixed: Variant = object.get("staticState")
	if fixed == null:
		fixed = object.get("lightState")
	return fixed.get(field) if fixed is Dictionary else null

static func _material(actor: Dictionary, record: Dictionary, fallback: int, tables: Dictionary) -> Variant:
	var attack_type := int(record.get("weaponAttackType", 0))
	var slot := 32 if attack_type == 2 else 16 if attack_type in [1, 6] else 0
	if slot == 0:
		return fallback
	var item := _equipped(actor, slot)
	if item.is_empty():
		return fallback
	if not tables.has("baseitems"):
		return null
	var base: Variant = item.get("baseItem")
	return int(_integer(tables.baseitems, int(base) if _whole(base) else -1, "WeaponMatType").value) & 255

static func _equipped(object: Dictionary, slot: int) -> Dictionary:
	for entry in object.get("appearance", {}).get("equipment", []):
		if int(entry.get("slot", 0)) == slot:
			var item: Variant = entry.get("item")
			return item if item is Dictionary else {}
	return {}

static func _whole(value: Variant) -> bool:
	return (value is int or value is float) and is_finite(float(value)) and float(value) == floorf(float(value))

static func _string(table: Dictionary, row: int, column: String) -> Dictionary:
	var cell := PhysicalTable.cell(table, row, column)
	var value: String = cell.text
	if value == "****":
		value = ""
	return {"found": cell.found and not value.is_empty(), "value": value}

static func _integer(table: Dictionary, row: int, column: String) -> Dictionary:
	# intEntry and nativeStringEntry have distinct reads. The former takes
	# the first case-insensitive key of the projected row and does not
	# interpret a hexadecimal default as hexadecimal.
	var rows: Array = table.get("orderedRows", [])
	var cell: Variant = Rows.field(rows[row], column) if row >= 0 and row < rows.size() else null
	var value := str(cell) if cell != null else str(table.get("defaultValue", ""))
	var found := cell != null and value not in ["", "****"]
	var hex_match := _hex.search(value) if found else null
	var decimal_match := _decimal.search(value) if hex_match == null else null
	var number := 0
	# The legacy provider applies JS ToInt32 to the parsed numeric value.
	if hex_match != null:
		number = _signed_word32(hex_match.get_string().hex_to_int())
	elif decimal_match != null:
		number = _signed_word32(decimal_match.get_string().to_int())
	return {"found": found, "value": number}

static func _signed_word32(value: int) -> int:
	var masked := value & 0xffffffff
	return masked - 0x100000000 if (masked & 0x80000000) != 0 else masked
