extends "res://tools/alloy/terrain_physics_check.gd"

# Exercise the CX change from an embedded AABB to an external walkmesh.
# Only the model changes first. Both WOK files are original installed assets.
const TILE := "tcn01_o12_01"
const QUAD = preload("res://tools/alloy/tile_pixels_check.gd").MODEL

func _floor_at(generation: int, mask: int, height: float) -> bool:
	var p: Array[Vector3] = [Vector3.INF]
	var result := _raw_cast(generation, mask, Vector3(X,7,12), Vector3(X,7,-1), p)
	return _expect(result.is_empty() and absf(p[0].z-height) < 0.001, "reloaded walkmesh " + str([result,p,height]))

func _replace(generation: int, keys: Array, tiles: int, walks: int) -> bool:
	var error: String = ClassDB.class_call_static(Output.BACKEND, &"reload_models", generation, keys, [], [])
	if not _expect(error.is_empty(), "CX model replacement " + error): return false
	var stats: Dictionary = JSON.parse_string(ClassDB.class_call_static(Output.BACKEND, &"stats"))
	return _expect(stats.modelReload.tiles == tiles and stats.modelReload.walkmeshes == walks
			and stats.presents == 0, "missing CX swaps " + str(stats.modelReload))

func _seal_cx(terrain: Terrain, surface: Surface, generation: int, original: bool, eye: Vector3) -> bool:
	if not super._seal_cx(terrain,surface,generation,original,eye): return false
	var mask: int = StockDmScenePick.walk_mask(surface.table)
	if not _floor_at(generation,mask,3.0): return false
	# Run --missing-texture to keep the SET's original replace_tex request.
	# It resolves to t_flag02, absent from both KEYs. Expect the same swaps
	# and retirement in both cases so a leaked reference fails the test.
	var simple := QUAD.replace("{size}","5").replace("auditquad",TILE)
	var missing := "--missing-texture" in OS.get_cmdline_user_args()
	if missing:
		if not _expect(terrain.definition.tiles[0].replacement_texture == "t_flag02" and simple.contains("replace_tex"),
				"expected original t_flag02 tile replacement"): return false
		for kind in [2033, 3, 6]:
			if not _expect(not _catalog.has_resource("t_flag02", kind), "replacement unexpectedly present"): return false
	else:
		simple = simple.replace("replace_tex","tcn01_stone20")
	var before: Dictionary = JSON.parse_string(ClassDB.class_call_static(Output.BACKEND, &"stats"))
	_catalog.install_development_entries({TILE + ":2002":{"identity":"external", "bytes":simple.to_ascii_buffer()}})
	if not _replace(generation,[TILE],1,0) or not _floor_at(generation,mask,3.0): return false
	var after: Dictionary = JSON.parse_string(ClassDB.class_call_static(Output.BACKEND, &"stats"))
	var failures := int(after.streaming.failed) - int(before.streaming.failed)
	if not _expect(failures == int(missing), "unexpected texture failures on CX replacement " + str(failures)): return false
	print("CX reload texture failures ", failures)
	if not _catalog.apply_resource_alias("S",2016,TILE,"tcn01_v01_01"): return false
	if not _replace(generation,[TILE+".wok"],1,1) or not _floor_at(generation,mask,0.0): return false
	if not _catalog.apply_resource_alias("C",2016,TILE): return false
	if not _replace(generation,[TILE+".wok"],1,2) or not _floor_at(generation,mask,3.0): return false
	_catalog.install_development_entries({})
	if not _replace(generation,[TILE],2,2) or not _floor_at(generation,mask,3.0): return false
	print("CX live walkmesh swap verified")
	return true
