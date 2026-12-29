extends SceneTree

const Catalog := preload("res://systems/native_data/resource_catalog.gd")
const EXTENSION := "res://tools/alloy/alloy.gdextension"
const MDL := 2002
const WOK := 2016
const TGA := 3
const DDS := 2033
var _failed := false
var _files: Array[String] = []

func _check(ok: bool, label: String) -> bool:
	if not ok:
		_failed = true
		push_error("Alloy catalog test failed — " + label)
	return ok

func _save(path: String, data: PackedByteArray) -> bool:
	var file := FileAccess.open(path, FileAccess.WRITE)
	if not _check(file != null, "open " + path): return false
	if not _files.has(path): _files.append(path)
	var written := file.store_buffer(data)
	file.close()
	return _check(written, "write " + path)

# Each placement is a real ASCII CX model with an attachment and a triangle.
# Two catalogs use the same requested name with different geometry.
func _model(name: String, parent: String = "null", extent: int = 1, references: Array = []) -> PackedByteArray:
	var mdl := """newmodel {name}
setsupermodel {name} {parent}
classification character
beginmodelgeom {name}
  node dummy rootnode
    parent NULL
  endnode
  node trimesh grip
    parent rootnode
    verts 3
      0 0 0
      {extent} 0 0
      0 1 0
    faces 1
      0 1 2 0 0 0 0 1
  endnode
"""
	for ref: Array in references:
		mdl += """  node reference %s
    parent rootnode
    position %s
    refModel %s
    reattachable 0
  endnode
""" % ref
	mdl += "endmodelgeom {name}\ndonemodel {name}\n"
	return mdl.format({"name":name, "parent":parent, "extent":extent}).to_ascii_buffer()

# CX expands these reference nodes into the tile's own part range. Give
# every model distinct geometry and material without asking for a texture.
func _reference_model(name: String, width: float, target: String = "", offset: String = "0 0 0",
		sibling: String = "") -> PackedByteArray:
	var mdl := """newmodel {name}
setsupermodel {name} null
classification tile
beginmodelgeom {name}
  node dummy {name}_r
    parent NULL
  endnode
  node trimesh {name}_m
    parent {name}_r
    diffuse {width} 0.5 1
    verts 3
      0 0 0
      {width} 0 0
      0 1 0
    faces 1
      0 1 2 0 0 0 0 1
  endnode
"""
	for edge: Array in [["x", target], ["y", sibling]]:
		if edge[1].is_empty(): continue
		mdl += """  node reference {name}_%s
    parent {name}_r
    position {offset}
    refModel %s
    reattachable 0
  endnode
""" % edge
	mdl += "endmodelgeom {name}\ndonemodel {name}\n"
	return mdl.format({"name":name, "width":width, "offset":offset}).to_ascii_buffer()

func _placement_files(loose: String) -> bool:
	# A readable binary wrapper claims a missing model block. The archive
	# supplies a valid model of the same name, which must stay hidden.
	var broken := PackedByteArray()
	broken.resize(12)
	broken.encode_u32(4, 128)
	var floor_data := """#MAXWALKMESH ASCII
beginwalkmeshgeom auditbody
node aabb floor
  parent NULL
  verts 3
    0 0 0
    1 0 0
    0 1 0
  faces 1
    0 1 2 1 0 0 0 4
  aabb 0 0 0 1 1 0 0
endnode
endwalkmeshgeom
"""
	var files := {
		"auditfirst.mdl":_model("auditfirst", "auditbase"),
		"auditsecond.mdl":_model("auditsecond", "auditbase", 2),
		"auditbase.mdl":_model("auditbase"),
		"auditorphan.mdl":_model("auditorphan", "auditnone"),
		"auditcyclea.mdl":_model("auditcyclea", "auditcycleb"),
		"auditcycleb.mdl":_model("auditcycleb", "auditcyclea"),
		"auditobjroot.mdl":_model("auditobjroot", "null", 1,
				[["port", "1 0 0", "auditobjmid"], ["starboard", "-1 0 0", "auditobjmid"]]),
		"auditobjmid.mdl":_model("auditobjmid", "null", 1, [["tip", "0 2 0", "auditobjleaf"]]),
		"auditobjleaf.mdl":_model("auditobjleaf"),
		"auditobjbad.mdl":_model("auditobjbad", "null", 1,
				[["good", "0 0 0", "auditobjmid"], ["bad", "0 0 1", "auditobjgone"],
				["later", "0 0 2", "auditobjmid"]]),
		"auditobjcycle.mdl":_model("auditobjcycle", "null", 1, [["again", "1 0 0", "auditobjcycle"]]),
		"auditobjlamp.mdl":_model("auditobjlamp", "null", 1, [["socket", "0 0 2", "fx_placeable01"]]),
		# No auditlod.mdl exists. The companion selects the actual primary.
		"auditlod.lod":"auditlod0\r\n6.5 auditlod1\r\n23 auditlod2\r\n".to_ascii_buffer(),
		"auditlodone.lod":"auditlod0\n".to_ascii_buffer(),
		"auditlodmiss.lod":"auditlod0\n6.5 auditlodgone\n23 auditlod2\n".to_ascii_buffer(),
		"auditlodbad.lod":"auditlod0\n6.5 auditlod1\n23 auditbad\n".to_ascii_buffer(),
		"auditlod0.mdl":_model("auditlod0", "null", 3),
		"auditlod1.mdl":_model("auditlod1", "null", 2, [["unused", "1 0 0", "auditlodextra"]]),
		"auditlod2.mdl":_model("auditlod2"),
		"auditlodextra.mdl":_model("auditlodextra"),
		"auditlodhost.mdl":_model("auditlodhost", "null", 1, [["socket", "0 0 2", "auditlod"]]),
		"auditlodloop.lod":"auditlodback\n6.5 auditlod1\n23 auditlod2\n".to_ascii_buffer(),
		"auditlodback.mdl":_model("auditlodback", "null", 1, [["again", "1 0 0", "auditlodloop"]]),
		# The installed placeables are real. This test supplies their .lod.
		"auditlodjar.lod":"plc_x0_jar\n6.5 plc_x0pot\n23 plc_x0_pot\n".to_ascii_buffer(),
		"auditreftile.mdl":_reference_model("auditreftile", 0.3, "auditrefmid", "1 2 0"),
		"auditrefmid.mdl":_reference_model("auditrefmid", 0.4, "auditrefleaf", "0 1 3"),
		"auditrefleaf.mdl":_reference_model("auditrefleaf", 0.5),
		"auditrefmiss.mdl":_reference_model("auditrefmiss", 0.6, "auditrefgone"),
		"auditrefsplit.mdl":_reference_model("auditrefsplit", 0.6, "auditrefmid", "0 0 0", "auditrefgone"),
		"auditrefparent.mdl":_reference_model("auditrefparent", 0.6, "auditrefmid", "0 0 0", "auditorphan"),
		"auditrefa.mdl":_reference_model("auditrefa", 0.7, "auditrefb"),
		"auditrefb.mdl":_reference_model("auditrefb", 0.8, "auditrefa"),
		"auditbad.mdl":broken,
		"auditfloor.wok":floor_data.replace("\n", "\r\n").to_ascii_buffer()
	}
	# Starting at 1 gives exactly eight reference edges. Starting at 0 adds a ninth.
	for depth in 10:
		var model := "auditdepth%d" % depth
		var target := "auditdepth%d" % (depth + 1) if depth < 9 else ""
		files[model + ".mdl"] = _reference_model(model, 0.25, target, "1 0 0")
	for filename: String in files:
		if not _save(loose.path_join(filename), files[filename]): return false
	return true

func _placement_aliases(catalog: Catalog, target: String, extent: int) -> bool:
	if not _check(catalog.apply_resource_alias("S", MDL, "auditbody", target)
			and catalog.apply_resource_alias("S", MDL, target, "auditbad")
			and catalog.apply_resource_alias("S", WOK, "auditbody", "auditfloor")
			and catalog.apply_resource_alias("S", WOK, "auditfloor", "auditnone"), "typed placement aliases"): return false
	_expect(catalog, "auditbody", MDL, _model(target, "auditbase", extent))
	return not _failed

# A real ERF V1.0 index and payload. No game installation or renderer is required.
func _archive(only: Array = []) -> PackedByteArray:
	var data := "ERF V1.0".to_ascii_buffer()
	data.resize(160)
	var entries := [["auditmdl", MDL, PackedByteArray([11])], ["auditone", MDL, PackedByteArray([22])],
			["auditrgb", DDS, PackedByteArray([33])], ["auditpixel", DDS, PackedByteArray([66])],
			["auditbad", MDL, _model("auditbad")]]
	if not only.is_empty(): entries = [only]
	data.encode_u32(16, entries.size())
	data.encode_u32(24, 160)
	data.encode_u32(28, 160 + entries.size() * 24)
	for i in entries.size():
		var key := str(entries[i][0]).to_ascii_buffer()
		key.resize(24)
		key.encode_u32(16, i)
		key.encode_u16(20, entries[i][1])
		data.append_array(key)
	var offset := 160 + entries.size() * 32
	for entry in entries:
		var payload: PackedByteArray = entry[2]
		var location := PackedByteArray()
		location.resize(8)
		location.encode_u32(0, offset)
		location.encode_u32(4, payload.size())
		data.append_array(location)
		offset += payload.size()
	for entry in entries: data.append_array(entry[2])
	return data

func _expect(catalog: Catalog, name: String, kind: int, bytes: PackedByteArray) -> void:
	var actual: Variant = catalog.resource_bytes(name, kind)
	_check(actual is PackedByteArray and actual == bytes, "raw payload of %s (%d)" % [name, kind])

func _native_check(catalog: Catalog) -> bool:
	var result: Variant = ClassDB.class_call_static(&"NwnAlloy", &"check_catalog", catalog)
	return _check(result is String and result.is_empty(), "native read returned " + str(result))

func _broken_catalog_read(folder: String, loose: String, base: String, name: String, type: int) -> bool:
	var path := folder.path_join(name + ".erf")
	if not _save(path, _archive([name, type, PackedByteArray([1, 2, 3])])): return false
	var bad := Catalog.new()
	if not _check(bad.mount_erf(base, 100) and bad.mount_directory(loose, 200) and bad.mount_erf(path, 300),
			"mount winning " + name): return false
	bad.build_resource_index()
	if not _check(bad.apply_resource_alias("S", MDL, "auditmdl", "auditone"), "catalog probe model"): return false
	if not _save(path, PackedByteArray([0])): return false
	var result: Variant = ClassDB.class_call_static(&"NwnAlloy", &"check_catalog", bad)
	return _check(result is String and result == "Alloy catalog read failed for %s: Resource archive changed; rebuild the native catalog" % name,
			"corrupt catalog entry must fail at " + name + " — " + str(result))

func _run(folder: String, loose: String) -> void:
	var base := folder.path_join("base.erf")
	var broken := folder.path_join("broken.erf")
	var expected := PackedByteArray([0, 1, 127, 128, 255])
	if not _save(base, _archive()) or not _save(broken, _archive()): return
	if not _placement_files(loose): return
	if not _save(loose.path_join("auditone.mdl"), expected): return
	if not _save(loose.path_join("audittwo.mdl"), PackedByteArray([99])): return
	if not _save(loose.path_join("auditmdl.tga"), PackedByteArray([77])): return
	if not _save(loose.path_join("auditrgb.tga"), PackedByteArray([255, 3, 0])): return
	# One 24-bit BGR pixel. CX's worker expands it to RGBA and receives the
	# sampler settings from the matching loose TXI.
	var pixel := PackedByteArray([0, 0, 2, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 0, 1, 0, 24, 0, 30, 70, 140])
	if not _save(loose.path_join("auditpixel.tga"), pixel): return
	if not _save(loose.path_join("auditpixel.txi"), "clamp 1\nfilter 0\nmipmap 0\n".to_ascii_buffer()): return
	# A native two-cell cycle requires the TGA even beside a DDS.
	var grid := pixel.duplicate()
	grid.encode_u16(12, 2)
	grid.append_array(PackedByteArray([17, 23, 42]))
	var cycle := "proceduretype cycle\nnumx 2\nnumy 1\nfps 5\n".to_ascii_buffer()
	if not _save(loose.path_join("auditgrid.dds"), PackedByteArray([42])): return
	if not _save(loose.path_join("auditgrid.tga"), grid): return
	if not _save(loose.path_join("auditgrid.txi"), cycle): return
	if not _save(loose.path_join("auditnogrid.dds"), PackedByteArray([42])): return
	if not _save(loose.path_join("auditnogrid.txi"), cycle): return

	var item := "PLT V1  ".to_ascii_buffer()
	item.resize(26)
	item.encode_u32(8, 10)
	item.encode_u32(16, 1)
	item.encode_u32(20, 1)
	item[24] = 30
	item[25] = 3
	if not _save(loose.path_join("nwa_pltprobe.plt"), item): return
	# Each native palette slot has two authored rows with distinct alpha.
	var palette := PackedByteArray([0, 0, 2, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 2, 0, 32, 8])
	var banks := ["pal_skin01", "pal_hair01", "pal_armor01", "pal_armor02", "pal_cloth01", "pal_leath01", "pal_tattoo01"]
	for bank in banks.size():
		var pixels := palette.duplicate()
		for row in 2:
			for x in 256:
				pixels.append_array(PackedByteArray([x, bank, row, 128 if row == 1 else 255]))
		if not _save(loose.path_join(banks[bank] + ".tga"), pixels): return
	if not _save(loose.path_join("audittie.tga"), PackedByteArray([44])): return
	if not _save(loose.path_join("audittie.dds"), PackedByteArray([55])): return
	var material := "renderhint normalandspecmapped\ntexture0 auditrgb\ncustomShaderVS auditvs\ncustomShaderFS auditfs\n"
	if not _save(loose.path_join("auditmat.mtr"), material.to_utf8_buffer()): return
	if not _save(loose.path_join("auditvs.shd"), "// vertex".to_utf8_buffer()): return
	if not _save(loose.path_join("auditfs.shd"), "// fragment".to_utf8_buffer()): return

	var catalog := Catalog.new()
	var install := OS.get_environment("NWNANALOG_CATALOG_TEST_INSTALL")
	if not install.is_empty():
		if not _check(catalog.mount_key(install.path_join("data/nwn_base.key"), install, 1),
				"installed archive " + catalog.failure): return
		var parser := preload("res://systems/native_data/area_definition.gd").new()
		var area := parser.load_network(catalog.fork(), {"tileset":"ttr01","width":2,"height":1,"tiles":[
			{"fields":{"14":0,"18":0,"24":0}}, {"fields":{"14":0,"18":0,"24":1,"2c":1}}]}, true)
		if not _check(not area.is_empty() and area.tiles[0].replacement_texture == "t_flag02" and
				area.tiles[1].replacement_texture == "t_flag02", "installed replacement table " + parser.failure): return
		if not _check(catalog.has_resource("oldf_head", 2072), "installed material oldf_head"): return
		for name in ["pmh0", "plc_x0_jar", "pmh0_head001", "fx_placeable01"]:
			if not _check(catalog.has_resource(name, MDL), "missing installed model " + name): return
	if not _check(catalog.mount_erf(base, 100), "base ERF"): return
	_expect(catalog, "auditone", MDL, PackedByteArray([22]))
	_expect(catalog, "auditbad", MDL, _model("auditbad"))
	_check(catalog.raster_type("auditrgb") == DDS, "archive raster before overlay")
	_check(catalog.raster_type("auditpixel") == DDS, "archive pixel before overlay")
	if not _check(catalog.mount_directory(loose, 200), "loose layer"): return
	catalog.build_resource_index()
	_check(catalog.raster_type("auditrgb") == TGA, "loose TGA outranks archived DDS")
	_check(catalog.raster_type("auditpixel") == TGA, "worker fixture selects loose TGA over archived DDS")
	_check(catalog.raster_type("audittie") == DDS, "DDS outranks TGA in the same layer")
	_expect(catalog, "auditrgb", DDS, PackedByteArray([33]))
	_expect(catalog, "auditrgb", TGA, PackedByteArray([255, 3, 0]))
	_check(catalog.resource_bytes("auditnone", MDL) == null, "absent model")
	_check(catalog.raster_type("auditnone") == 0, "absent raster")
	_check(catalog.apply_resource_alias("S", MDL, "AUDITMDL", "auditone"), "model alias")
	_check(catalog.apply_resource_alias("S", MDL, "auditone", "audittwo"), "second model alias")
	_expect(catalog, "AuDitMDL", MDL, expected)
	_expect(catalog, "auditone", MDL, PackedByteArray([99]))
	_expect(catalog, "auditmdl", TGA, PackedByteArray([77]))
	_check(catalog.apply_resource_alias("C", MDL, "auditmdl"), "clear alias")
	_expect(catalog, "auditmdl", MDL, PackedByteArray([11]))
	_check(catalog.apply_resource_alias("S", MDL, "auditmdl", "auditone"), "restore alias")

	if not _placement_aliases(catalog, "auditfirst", 1): return
	var next := Catalog.new()
	if not _check(next.mount_erf(base, 100) and next.mount_directory(loose, 200), "replacement catalog"): return
	next.build_resource_index()
	if not _check(next.apply_resource_alias("S", MDL, "auditmdl", "auditone")
			and next.apply_resource_alias("S", MDL, "auditone", "audittwo"), "replacement model aliases"): return
	if not _placement_aliases(next, "auditsecond", 2): return

	# Both catalogs include a working model. Damage the selected higher layer
	# after indexing, before either its payload or its source cache is read.
	var bad := Catalog.new()
	if not _check(bad.mount_erf(base, 100) and bad.mount_directory(loose, 200)
			and bad.mount_erf(broken, 300), "second catalog with winning archive"): return
	bad.build_resource_index()
	if not _save(broken, PackedByteArray([0])): return
	var failure: Variant = bad.resource_bytes("auditmdl", MDL)
	_check(failure is String and not failure.is_empty(), "corrupt winner must fail despite lower model")

	if not GDExtensionManager.is_extension_loaded(EXTENSION):
		if not _check(GDExtensionManager.load_extension(EXTENSION) == GDExtensionManager.LOAD_STATUS_OK,
				"load Alloy extension"): return
	if not _check(ClassDB.class_has_method(&"NwnAlloy", &"check_catalog"), "catalog check registered"): return
	if not _native_check(catalog): return
	# No live owner exists here. Exercise actual native argument handling and
	# the managed lifetime rejection without opening the renderer.
	var inactive: Variant = ClassDB.class_call_static(&"NwnAlloy", &"set_tile_lights",
		40, 1, 1.0, 0.15, 0.1, 0.4, 0.4, 0.95)
	if not _check(inactive is String and inactive.contains("Alloy is not running on its owner thread"),
			"tile lights reached an inactive session — " + str(inactive)): return
	var invalid: Variant = ClassDB.class_call_static(&"NwnAlloy", &"set_tile_lights",
		40, 1, 1.0, 0.15, 0.1, 0.4, 0.4, NAN)
	if not _check(invalid == "Nonfinite Alloy argument", "nonfinite color reached the host"): return
	if not install.is_empty(): print("Alloy installed catalog placements verified")
	var rejected: Variant = ClassDB.class_call_static(&"NwnAlloy", &"check_catalog", bad)
	_check(rejected is String and not rejected.is_empty(), "native read must reject the second catalog")
	if not _broken_catalog_read(folder, loose, base, "pal_tattoo01", TGA): return
	if not _broken_catalog_read(folder, loose, base, "auditmat", 2072): return
	if not _broken_catalog_read(folder, loose, base, "auditvs", 2069): return
	if not _native_check(next): return
	print("Alloy palette, material and shader read failures and recovery verified")

func _initialize() -> void:
	var folder := ProjectSettings.globalize_path("res://.cache/alloy").path_join(
		"catalog-inputs-%d-%d" % [OS.get_process_id(), Time.get_ticks_usec()])
	var loose := folder.path_join("loose")
	if _check(not DirAccess.dir_exists_absolute(folder) and DirAccess.make_dir_recursive_absolute(loose) == OK,
			"create isolated fixture"):
		_run(folder, loose)
		for path in _files:
			_check(DirAccess.remove_absolute(path) == OK, "remove fixture file " + path)
		_check(DirAccess.remove_absolute(loose) == OK and DirAccess.remove_absolute(folder) == OK,
			"remove isolated fixture directories")
	if not _failed: print("Alloy catalog inputs verified")
	quit(1 if _failed else 0)
