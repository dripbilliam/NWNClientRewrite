extends RefCounted
# Keep file names for the development reload watcher. CX resolves and
# owns the images and material parameters used for drawing.
const Digest = preload("res://systems/native_data/prepared_cache.gd")
const REVISION := "watched-material-sources-v1"
const MAX_MATERIAL_BYTES := 65536
const MAP_SLOTS := {2: "spec", 3: "roughness", 5: "emissive", 11: "orm"}
const MAP_PROGRAMS := ["vslit_nm/fslit_nm", "vslit_sm_nm/fslit_sm_nm"]
const PLAIN_PROGRAMS := ["vslit/fslit", "vslit_sm/fslit_sm"]
const SCALAR_FIELDS := {
	"specularity": "specularity", "roughness": "roughness", "metallicness": "metallicness",
	"cxroughness": "cx_roughness", "cxmetallic": "cx_metallic", "cxemissivestrength": "cx_emissive_strength",
}
const RASTER_FORMATS := ["rgba8", "dxt1_rgb", "dxt1_rgba", "dxt3", "dxt5"]


static func watch_sources(model: Dictionary, primary_rasters: Dictionary, catalog) -> Dictionary:
	var materials: Dictionary = {}
	var watched_sources: Dictionary = {}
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
		var watched_rasters := PackedStringArray()
		for role: String in material.maps:
			var name: String = material.maps[role]
			if not watched_rasters.has(name): watched_rasters.append(name)
		watched_sources[index] = {"source":source, "rasters":watched_rasters}
	catalog.failure = prior_failure
	if watched_sources.is_empty():
		return {}
	var candidate := model.duplicate()
	candidate.nodes = parts.duplicate()
	for index: int in watched_sources:
		var row: Dictionary = parts[index].duplicate()
		row.enhanced_material_sources = watched_sources[index]
		candidate.nodes[index] = row
	return {"model": candidate, "identity": Digest.digest(var_to_bytes([REVISION, watched_sources]))}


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
