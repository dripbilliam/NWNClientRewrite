extends RefCounted

const Integers = preload("res://systems/native_data/ruleset_cache.gd")
const DEFAULT_MATERIAL := 3
const QUADRANTS := Vector4(0.25, 0.25, 0.25, 0.25)

# CNWTileSet::LoadTileSet 1402c6890 reads atof fields as float32 and
# resolves an empty GrassTextureName to "grass".
static func tileset_default(fields: Dictionary) -> Dictionary:
	var texture := str(fields.get("GrassTextureName", ""))
	var values := PackedFloat32Array()
	for key in ["Density", "Height", "AmbientRed", "AmbientGreen", "AmbientBlue",
			"DiffuseRed", "DiffuseGreen", "DiffuseBlue"]:
		values.append(str(fields.get(key, "")).to_float())
	return {
		"enabled": Integers.atoi(str(fields.get("Grass", ""))) != 0,
		"material": material("grass" if texture.is_empty() else texture, values),
	}

# CNWArea reads the authored fields at 140361330. PackAreaIntoMessage
# 14036390c sends the disable flag and the eight fields in the same order.
# Initial area admission at 1407dcc09 publishes overrides before the default.
static func area_materials(default_info: Dictionary, area: Dictionary, network_area: Dictionary) -> Dictionary:
	var materials := {}
	var default_disabled := bool(area.get("GrassDefDisabled", false))
	if network_area.is_empty():
		var overrides: Variant = area.get("GrassOverrides")
		if overrides is Dictionary and overrides.get("GrassOvrList") is Array:
			for entry in overrides.GrassOvrList:
				var id := int(entry.get("GrassMaterialId", 0)) & 0xff
				var values := PackedFloat32Array([
					entry.get("GrassDensity", 0.0), entry.get("GrassHeight", 0.0),
					entry.get("GrassAmbientX", 0.0), entry.get("GrassAmbientY", 0.0), entry.get("GrassAmbientZ", 0.0),
					entry.get("GrassDiffuseX", 0.0), entry.get("GrassDiffuseY", 0.0), entry.get("GrassDiffuseZ", 0.0),
				])
				materials[id] = material(str(entry.get("GrassTexture", "")), values)
	else:
		default_disabled = bool(network_area.get("fields", {}).get("368", false))
		for entry in network_area.get("grass", []):
			var fields: Dictionary = entry.fields
			var values := PackedFloat32Array()
			for offset in ["28", "2c", "30", "34", "38", "3c", "40", "44"]:
				values.append(float(fields[offset]))
			materials[int(entry.field10)] = material(str(entry.name), values)
	if not default_disabled and not materials.has(DEFAULT_MATERIAL) and default_info.get("enabled", false):
		materials[DEFAULT_MATERIAL] = default_info.material.duplicate()
	return materials

static func material(texture: String, values: PackedFloat32Array) -> Dictionary:
	# CAurGrassInfo's constructor at 14006b4d0 initializes four equal weights.
	return {
		"texture": texture.left(31), "density": values[0], "height": values[1],
		"ambient": Vector3(values[2], values[3], values[4]),
		"diffuse": Vector3(values[5], values[6], values[7]),
		"quadrant_weights": QUADRANTS,
	}
