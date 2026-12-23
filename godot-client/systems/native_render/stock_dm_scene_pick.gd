extends RefCounted

const Identity := preload("res://systems/native_data/player_identity.gd")

static func allows_control_mode(replicated: Dictionary) -> bool:
	# Set by the ordinary U/0x2000 reader at 0x1407855a8/0x1407855b3.
	# CNWCCreature starts with a sentinel master, which yields mode zero.
	var master: Variant = replicated.get("master", Identity.INVALID)
	if not Identity.integer(master, 0xffffffff): return false
	if int(master) == Identity.INVALID: return true
	var mode: Variant = replicated.get("field908")
	return Identity.integer(mode, 0xffff) and int(mode) in [0, 8]

static func walk_mask(table: Dictionary) -> Variant:
	var columns: Variant = table.get("columns")
	var rows: Variant = table.get("orderedCells")
	if not columns is Array or not rows is Array or rows.size() > 255: return null
	var column := -1
	for index: int in columns.size():
		if str(columns[index]).nocasecmp_to("Walk") == 0:
			column = index
			break
	var decimal := RegEx.create_from_string("^\\s*[-+]?[0-9]+")
	var hexadecimal := RegEx.create_from_string("^0[xX]([0-9a-fA-F]+)")
	var result := 0
	for index: int in rows.size():
		var row: Variant = rows[index]
		if not row is Array or column >= row.size(): return null
		var cell := str(row[column] if column >= 0 else table.get("defaultValue", ""))
		var value := 0
		var matched := hexadecimal.search(cell)
		if matched != null:
			var bits := matched.get_string(1).lstrip("0")
			if bits.length() > 8: return null
			value = bits.hex_to_int() if not bits.is_empty() else 0
			if value > 0x7fffffff: value -= 0x100000000
		else:
			matched = decimal.search(cell)
			if matched != null: value = clampi(matched.get_string().to_int(), -2147483648, 2147483647)
		# RecalculateWalkableMaterials 0x1406d97a6 sign-extends GetINTEntry's
		# integer and performs the x64 shift. Most shipped rows are 0 or 1.
		result |= value << (index & 63)
	return result
