extends RefCounted
# Optional channels for the ordinary native material. This parser does not
# replace the stock generic MTR program, texture overrides, or alpha policy.
const Digest = preload("res://systems/native_data/prepared_cache.gd")
const REVISION := "authored-enhanced-material-v1"
const MAX_MATERIAL_BYTES := 65536
const MAP_SLOTS := {2: "spec", 3: "roughness", 5: "emissive", 11: "orm"}
const MAP_PROGRAMS := ["vslit_nm/fslit_nm", "vslit_sm_nm/fslit_sm_nm"]
const PLAIN_PROGRAMS := ["vslit/fslit", "vslit_sm/fslit_sm"]
const MAP_HINTS := ["normalandspecmapped", "normalandtangents", "normaltangents"]
const SCALAR_FIELDS := {
	"specularity": "specularity", "roughness": "roughness", "metallicness": "metallicness",
	"cxroughness": "cx_roughness", "cxmetallic": "cx_metallic", "cxemissivestrength": "cx_emissive_strength",
}
const RASTER_FORMATS := ["rgba8", "dxt1_rgb", "dxt1_rgba", "dxt3", "dxt5"]


static func read(model: Dictionary, primary_rasters: Dictionary, catalog, raster_for: Callable) -> Dictionary:
	var materials: Dictionary = {}
	var resolved_maps: Dictionary = {}
	var texture_records: Dictionary = {}
	var used_sources: Dictionary = {}
	var bindings: Dictionary = {}
	var watched_sources: Dictionary = {}
	var dependencies: Array = []
	var parts: Array = model.get("nodes", [])
	var prior_failure: String = catalog.failure
	for index in parts.size():
		var part: Dictionary = parts[index]
		var mesh: Dictionary = part.get("mesh", {})
		var bitmap := str(mesh.get("material_bitmap", "")).to_lower()
		var texture_names: Array = mesh.get("textures", [])
		if not mesh.get("render", false) or mesh.get("indices", PackedInt32Array()).is_empty() \
				or texture_names.is_empty() or str(texture_names[0]).to_lower() != bitmap or not _resref(bitmap) \
				or part.has("emitter") or part.has("reference") or part.has("garment_material") \
				or part.has("stock_bumpy_shiny_identity"):
			continue
		var primary: Dictionary = primary_rasters.get(bitmap, {})
		if not _raster_supported(primary):
			continue
		var source := str(mesh.get("material_name", "")).to_lower()
		if source in ["", "null"]:
			source = bitmap
		if not _resref(source):
			continue
		if not materials.has(source):
			materials[source] = {}
			if catalog.has_resource(source, 2072):
				var bytes: PackedByteArray = catalog.get_resource(source, 2072)
				if catalog.failure.is_empty():
					materials[source] = parse(bytes)
				catalog.failure = prior_failure
		var material: Dictionary = materials[source]
		if material.is_empty() or material.get("bitmap", bitmap) != bitmap:
			continue
		var maps: Dictionary = {}
		var use_map_slots := _has_map_stage(part, material)
		var watched_rasters := PackedStringArray()
		for role: String in material.maps:
			if role != "orm" and not use_map_slots:
				continue
			var name: String = material.maps[role]
			if not watched_rasters.has(name): watched_rasters.append(name)
			if not resolved_maps.has(name):
				catalog.failure = ""
				var raster: Dictionary = raster_for.call(name)
				resolved_maps[name] = raster if catalog.failure.is_empty() and _raster_supported(raster) else {}
				catalog.failure = prior_failure
			var raster: Dictionary = resolved_maps[name]
			if raster.is_empty():
				continue
			var texture_key := role + ":" + str(raster.sha256)
			var map := {"texture_key": texture_key, "resource": name, "sha256": str(raster.sha256)}
			maps[role] = map
			if not texture_records.has(texture_key):
				texture_records[texture_key] = raster
				dependencies.append({"name": name, "role": "enhanced_material_" + role, "sha256": map.sha256})
		watched_sources[index] = {"source":source, "rasters":watched_rasters}
		var factors: Dictionary = material.factors.duplicate()
		if not maps.has("orm"):
			factors.erase("cx_orm")
		if not maps.has("emissive"):
			factors.erase("cx_emissive_strength")
		if maps.is_empty() and factors.is_empty():
			continue
		if not used_sources.has(source):
			used_sources[source] = true
			dependencies.append({"name": source, "role": "enhanced_material_source", "sha256": material.sha256})
		var identity := Digest.digest(var_to_bytes([REVISION, source, material.sha256, maps, factors]))
		bindings[index] = {"identity": identity, "source": source, "material_sha256": material.sha256,
			"maps": maps, "factors": factors}
	catalog.failure = prior_failure
	if watched_sources.is_empty():
		return {}
	var candidate := model.duplicate()
	candidate.nodes = parts.duplicate()
	var identities: Dictionary = {}
	for index: int in watched_sources:
		var row: Dictionary = parts[index].duplicate()
		row.enhanced_material_sources = watched_sources[index]
		if bindings.has(index): row.enhanced_material = bindings[index]
		candidate.nodes[index] = row
		if bindings.has(index): identities[index] = row.enhanced_material.identity
	candidate.enhanced_material_parts = identities
	return {"model": candidate, "textures": texture_records, "dependencies": dependencies,
		"identity": Digest.digest(var_to_bytes([REVISION, identities, watched_sources]))}


static func parse(bytes: PackedByteArray, strict := false) -> Dictionary:
	if bytes.is_empty() or bytes.size() > MAX_MATERIAL_BYTES:
		return {}
	var text := bytes.get_string_from_ascii()
	var slots: Dictionary = {}
	var factors: Dictionary = {}
	var vertex := ""
	var fragment := ""
	var hint := ""
	for source in text.split("\n"):
		var line := source.get_slice("#", 0).get_slice("//", 0).strip_edges()
		if line.is_empty():
			continue
		var fields := line.replace("\t", " ").split(" ", false)
		if fields.size() < 2:
			if strict: return {}
			continue
		var field := fields[0].to_lower()
		var value := fields[1].to_lower()
		match field:
			"bitmap", "texture0":
				slots[0] = value
			"texture2", "texture3", "texture5", "texture11":
				slots[int(field.substr(7))] = value
			"texture4", "texture6", "texture7", "texture8", "texture9", "texture10":
				if value != "null":
					return {}
			"renderhint":
				hint = value
			"customshadervs":
				vertex = value
			"customshaderfs":
				fragment = value
			"customshadergs":
				return {}
			"twosided", "volumetric", "sample_framebuffer":
				if value not in ["false", "0"]:
					return {}
			"parameter":
				if not _factor(fields, factors, strict):
					return {}
	# Paired content participates only where its exact stock program is known.
	# Empty material names and texture declarations are not guessed.
	var program := vertex + "/" + fragment
	if program != "/" and program not in MAP_PROGRAMS and program not in PLAIN_PROGRAMS:
		return {}
	var maps: Dictionary = {}
	for slot: int in MAP_SLOTS:
		var name := str(slots.get(slot, ""))
		if strict and slots.has(slot) and name != "null" and not _resref(name): return {}
		if _resref(name):
			maps[MAP_SLOTS[slot]] = name
	if maps.is_empty() and factors.is_empty():
		return {}
	var result := {"sha256": Digest.digest(bytes), "maps": maps, "factors": factors, "program": program, "hint": hint}
	if slots.has(0):
		if strict and not _resref(slots[0]): return {}
		result.bitmap = slots[0]
	return result


static func _resref(name: String) -> bool:
	if name.is_empty() or name.length() > 16 or name == "null":
		return false
	for index in name.length():
		var code := name.unicode_at(index)
		if not (code == 95 or (code >= 48 and code <= 57) or (code >= 97 and code <= 122)):
			return false
	return true


static func _has_map_stage(part: Dictionary, material: Dictionary) -> bool:
	if material.program in MAP_PROGRAMS:
		return true
	if material.program in PLAIN_PROGRAMS:
		return false
	var mesh: Dictionary = part.mesh
	var hint: int = mesh.get("static_light_hint", 0)
	if hint != 0:
		return hint in [2, 3]
	var node_hint := str(part.get("properties", {}).get("renderhint", "")).to_lower()
	return node_hint in MAP_HINTS or (node_hint.is_empty() and material.hint in MAP_HINTS)


static func _raster_supported(record: Dictionary) -> bool:
	return not record.is_empty() and str(record.get("error", "")).is_empty() \
		and not record.get("cube", false) and not str(record.get("sha256", "")).is_empty() \
		and record.get("value", {}).get("format", "") in RASTER_FORMATS


static func _factor(fields: PackedStringArray, factors: Dictionary, strict: bool) -> bool:
	if fields.size() < 3:
		return not strict
	var storage := fields[1].to_lower()
	var name := fields[2].to_lower()
	if name in ["cxsnowcover", "cxrainwetness", "cxclearcoat", "cxclearcoatroughness", "cxsheencolor", "cxsheenroughness"]:
		return true
	if name == "cxorm":
		if fields.size() == 4 and ((storage == "int" and fields[3].is_valid_int()) \
				or (storage == "float" and fields[3].is_valid_float() and is_finite(fields[3].to_float()))):
			factors.cx_orm = fields[3].to_int() != 0 if storage == "int" else fields[3].to_float() > 0.5
			return true
		return not strict
	if name == "customspecularcolor":
		if fields.size() == 6 and storage == "float":
			var color := Vector3(_finite_number(fields[3]), _finite_number(fields[4]), _finite_number(fields[5]))
			if color.is_finite():
				if color == Vector3.ZERO: factors.erase("specular_color")
				else: factors.specular_color = color.clamp(Vector3.ZERO, Vector3.ONE)
				return true
		return not strict
	if not SCALAR_FIELDS.has(name):
		return false
	if storage == "float" and fields.size() == 4:
		var value := _finite_number(fields[3])
		if is_finite(value):
			factors[SCALAR_FIELDS[name]] = clampf(value, 0.0, 100.0 if name == "cxemissivestrength" else 1.0)
			return true
	return not strict


static func _finite_number(text: String) -> float:
	return text.to_float() if text.is_valid_float() else NAN
