extends RefCounted

# NWNCX Alloy Db/TileBuild.Blank.cs, Pass/FogVolume.TileMask.cs.
# One owner per terrain. The visibility runtime owns and updates the map.
const EDGE := 32
var _visibility: Array = []
var _models: Dictionary = {}
var _walks: Dictionary = {}
var _packet := PackedByteArray()
var _dirty := true
var _last_interior := false
var _last_border := 0
var _last_surfaces := -1

static func solid(surface: int) -> bool:
	return surface < 0 or surface >= 64 or surface == 0 or surface == 2 or surface == 7

static func blank_walk(materials: Array) -> bool:
	for surface in materials:
		if not solid(int(surface)):
			return false
	return not materials.is_empty()

# Only an absent PartAABB falls through to the WOK. An empty one is lit.
static func blank_model(model: Dictionary) -> Variant:
	var aabb := false
	var faces := 0
	for part in model.get("nodes", []):
		if not part.get("features", []).has("aabb"):
			continue
		aabb = true
		var surfaces: PackedInt32Array = part.get("mesh", {}).get("native_surface_types", PackedInt32Array())
		for surface in surfaces:
			if not solid(surface):
				return false
		faces += surfaces.size()
	return faces > 0 if aabb else null

func accept_model(resource: String, model: Dictionary) -> void:
	_models[resource] = blank_model(model)
	_dirty = true

func bind_visibility(states: Array) -> void:
	_visibility = states
	_dirty = true

func visibility_changed() -> void:
	_dirty = true

func _blank(resource: String, meshes: Dictionary) -> bool:
	var model: Variant = _models.get(resource)
	if model != null:
		return model
	if not meshes.has(resource):
		return false
	if not _walks.has(resource):
		_walks[resource] = blank_walk(meshes[resource].materials)
	return _walks[resource]

# border is 0 without a ring, 1 with only blank tiles, 2 with a lit tile.
func packet(definition: Dictionary, meshes: Dictionary, border: int, interior: bool) -> PackedByteArray:
	if definition.is_empty():
		return PackedByteArray()
	if not _dirty and _last_surfaces == meshes.size() and _last_border == border and _last_interior == interior:
		return _packet
	_last_surfaces = meshes.size()
	_last_border = border
	_last_interior = interior
	_dirty = false
	var rows := PackedInt32Array()
	rows.resize(4 + EDGE)
	var width := mini(int(definition.width), EDGE)
	var height := mini(int(definition.height), EDGE)
	var outside_dark := border == 1 or (border == 0 and interior)
	var any_dark := false
	for y in height:
		var bits := 0
		for x in width:
			var index := y * int(definition.width) + x
			if (index < _visibility.size() and int(_visibility[index]) == 0) or _blank(definition.tiles[index].model, meshes):
				bits |= 1 << x
		rows[4 + y] = bits
		any_dark = any_dark or bits != 0
	if any_dark or outside_dark:
		rows[0] = width
		rows[1] = height
		rows[2] = int(outside_dark)
	_packet = rows.to_byte_array()
	return _packet
