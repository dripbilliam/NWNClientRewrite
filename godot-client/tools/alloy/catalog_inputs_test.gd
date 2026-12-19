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
func _model(name: String, parent: String = "null", extent: int = 1) -> PackedByteArray:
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
endmodelgeom {name}
donemodel {name}
"""
	return mdl.format({"name":name, "parent":parent, "extent":extent}).to_ascii_buffer()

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
		"auditbad.mdl":broken,
		"auditfloor.wok":floor_data.replace("\n", "\r\n").to_ascii_buffer()
	}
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
func _archive() -> PackedByteArray:
	var data := "ERF V1.0".to_ascii_buffer()
	data.resize(160)
	var entries := [["auditmdl", MDL, PackedByteArray([11])], ["auditone", MDL, PackedByteArray([22])],
			["auditrgb", DDS, PackedByteArray([33])], ["auditpixel", DDS, PackedByteArray([66])],
			["auditbad", MDL, _model("auditbad")]]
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
	var material := "texture0 auditrgb\ncustomShaderVS auditvs\ncustomShaderFS auditfs\n"
	if not _save(loose.path_join("auditmat.mtr"), material.to_utf8_buffer()): return
	if not _save(loose.path_join("auditvs.shd"), "// vertex".to_utf8_buffer()): return
	if not _save(loose.path_join("auditfs.shd"), "// fragment".to_utf8_buffer()): return

	var catalog := Catalog.new()
	var install := OS.get_environment("NWNANALOG_CATALOG_TEST_INSTALL")
	if not install.is_empty():
		if not _check(catalog.mount_key(install.path_join("data/nwn_base.key"), install, 1),
				"installed archive " + catalog.failure): return
		for name in ["plc_x0_jar", "pmh0_head001", "fx_placeable01"]:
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
	if not install.is_empty(): print("Alloy installed catalog placements verified")
	var rejected: Variant = ClassDB.class_call_static(&"NwnAlloy", &"check_catalog", bad)
	_check(rejected is String and not rejected.is_empty(), "native read must reject the second catalog")
	_native_check(next)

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
