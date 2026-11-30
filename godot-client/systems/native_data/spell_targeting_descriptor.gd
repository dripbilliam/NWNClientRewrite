extends RefCounted

const Rules = preload("res://systems/native_data/game_ui_rules.gd")
const SHAPES := {"sphere": 1, "rectangle": 2, "cone": 3, "hsphere": 4}
const RANGE_ROWS := {"P": 1, "T": 1, "S": 2, "M": 3, "L": 4}
const FLOAT_PREFIX := "^\\s*[+-]?(?:[0-9]+\\.?[0-9]*|\\.[0-9]+)(?:[eE][+-]?[0-9]+)?"
static var float_prefix: RegEx

static func finite_float(value: Variant) -> float:
	# The 2DA loader reads the leading float and stores it at f32 precision.
	var number := 0.0
	if value is float or value is int:
		number = float(value)
	elif value is String:
		if float_prefix == null: float_prefix = RegEx.create_from_string(FLOAT_PREFIX)
		var prefix := float_prefix.search(value)
		if prefix != null: number = prefix.get_string().to_float()
	var packed := PackedFloat32Array([number])
	return packed[0] if is_finite(packed[0]) else 0.0

static func range_for(spell: Dictionary, table: Dictionary) -> float:
	# 140704a50 matches the exact upper-case class. P/T share the touch row.
	var index: int = RANGE_ROWS.get(str(Rules.cell(spell, "Range", "")), -1)
	if index < 0 or table.is_empty(): return 0.0
	var rows: Array = table.get("orderedRows", [])
	if index >= rows.size(): return finite_float(table.get("defaultValue", ""))
	return finite_float(Rules.cell(rows[index], "PrimaryRange", table.get("defaultValue", "")))

static func for_spell(spell_id: int, spell: Dictionary, ranges: Dictionary, override: Dictionary = {}, feat_id: int = -1) -> Dictionary:
	if spell_id < 0 or spell.is_empty(): return {}
	var authored_shape: int = SHAPES.get(str(Rules.cell(spell, "TargetShape", "")).to_lower(), 0)
	return {
		"shape": Rules.number(override.get("shape", authored_shape), 0),
		"sizeX": finite_float(override.get("sizeX", Rules.cell(spell, "TargetSizeX"))),
		"sizeY": finite_float(override.get("sizeY", Rules.cell(spell, "TargetSizeY"))),
		"flags": Rules.number(override.get("flags", Rules.cell(spell, "TargetFlags")), 0),
		"range": range_for(spell, ranges),
		"spellId": spell_id,
		"featId": feat_id,
	}
