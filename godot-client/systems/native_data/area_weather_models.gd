extends RefCounted

# C2DA weather types are byte indices into ordered rows, independent of
# printed labels. Preserve missing cells for CX's own model selection.
static func column(table: Dictionary) -> Array:
	var key := "ModelLightning"
	for name in table.columns:
		if str(name).nocasecmp_to(key) == 0:
			key = str(name)
			break
	var cells: Array = []
	for row in mini(256, table.orderedRows.size()):
		cells.append(str(table.orderedRows[row].get(key, "")))
	return cells

static func publish(generation: int, table: Dictionary) -> String:
	return ClassDB.class_call_static(&"NwnAlloy", &"weather_models", generation, column(table))
