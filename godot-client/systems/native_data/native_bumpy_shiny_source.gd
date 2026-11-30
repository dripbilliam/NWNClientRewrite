extends RefCounted

const Cache := preload("res://systems/native_data/prepared_cache.gd")
const REVISION := "stock-bumpy-shiny-companion-1"

static func primary_bitmap(part: Dictionary) -> String:
	var mesh: Dictionary = part.get("mesh", {})
	var slots: Array = mesh.get("textures", [])
	if not mesh.get("render", false) or slots.is_empty() or not part.get("garment_material", {}).is_empty():
		return ""
	var bitmap := str(slots[0]).to_lower()
	var source := str(mesh.get("material_bitmap", "")).to_lower()
	if not source.is_empty() and source != bitmap:
		return ""
	return bitmap if bitmap != "null" else ""

static func companion_name(txi: PackedByteArray) -> String:
	var name := ""
	for line in txi.get_string_from_ascii().replace("\r","\n").split("\n",false):
		var words := line.strip_edges().replace("\t"," ").split(" ", false, 2)
		if words.size() < 2 or words[0].to_lower() != "bumpyshinytexture":
			continue
		name = words[1].to_lower()
	if name.length() > 16 or name == "null":
		return ""
	for character in name:
		if not character in "abcdefghijklmnopqrstuvwxyz0123456789_-":
			return ""
	return name

static func bind(bitmap: String, primary_txi: PackedByteArray, companion: String, cube: Dictionary) -> Dictionary:
	if not cube.get("cube", false) or cube.get("stock_cube_name") != companion or not cube.has("stock_cube_txi_sha256") or not cube.has("value"):
		return {}
	var source_identity := Cache.digest(var_to_bytes([REVISION, bitmap, Cache.digest(primary_txi),
		companion, cube.stock_cube_txi_sha256, cube.sha256, cube.cube_face_size, cube.value.generate_mips]))
	return {"identity":source_identity, "primary":bitmap, "companion":companion, "cube_resource":cube}

static func supported_tga(bytes: PackedByteArray) -> bool:
	return bytes.size() >= 18 and bytes[1] == 0 and bytes[2] in [2, 10] and bytes[16] in [24, 32]
