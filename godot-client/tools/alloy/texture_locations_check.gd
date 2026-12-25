extends SceneTree

const Catalog := preload("res://systems/native_data/resource_catalog.gd")
const DDS := 2033
const SHD := 2069

class ShaderCatalog extends Catalog:
	var missing_stock: Dictionary = {}

	func texture_location(name: String, type: int) -> Variant:
		var location: Variant = super.texture_location(name, type)
		# cx_* names are optional overrides of Alloy's own stages and libraries.
		if type == SHD and location == null and not name.begins_with("cx_"):
			missing_stock[name] = true
		return location

var failed := false

func check(ok: bool, label: String) -> bool:
	if not ok:
		failed = true
		push_error(label)
	return ok

func write(path: String, data: PackedByteArray) -> bool:
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null: return false
	var saved := file.store_buffer(data)
	file.close()
	return saved

func make_hak(data: PackedByteArray) -> PackedByteArray:
	var out := "HAK V1.0".to_ascii_buffer()
	out.resize(160)
	out.encode_u32(16, 2)
	out.encode_u32(24, 160)
	out.encode_u32(28, 208)
	out.append_array("locfile".to_ascii_buffer())
	out.resize(184)
	out.append_array("locarchive".to_ascii_buffer())
	out.resize(224)
	out.encode_u16(180, DDS)
	out.encode_u32(200, 1)
	out.encode_u16(204, DDS)
	for i in 2:
		out.encode_u32(208 + 8 * i, 224)
		out.encode_u32(212 + 8 * i, data.size())
	out.append_array(data)
	return out

func check_cx(root: String, name: String, location: Array, table_kind: int) -> bool:
	var args := OS.get_cmdline_user_args()
	if args.size() == 1 or args[1] == "session": return true
	var repo := ProjectSettings.globalize_path("res://").path_join("..").simplify_path()
	var dotnet := repo.path_join(".cache/alloy-toolchain/dotnet/dotnet.exe")
	var assembly := repo.path_join(".cache/cx18/.cache/" + args[1] + "/bin/StartupCheck.dll")
	var cmd := PackedStringArray([assembly, "--texture", root.path_join("data/nwn_base.key"), name])
	for field in location: cmd.append(str(field))
	cmd.append(str(table_kind))
	var output: Array = []
	var rc := OS.execute(dotnet, cmd, output, true)
	for line in output: print(str(line).strip_edges())
	return check(rc == 0, "CX rejected the catalog location")

func run(root: String, scratch: String) -> bool:
	var session := OS.get_cmdline_user_args().size() == 2 and OS.get_cmdline_user_args()[1] == "session"
	var catalog := ShaderCatalog.new()
	if session:
		if not check(catalog.mount_install(root), catalog.failure): return false
	elif not check(catalog.mount_key(root.path_join("data/nwn_base.key"), root), catalog.failure): return false
	var names := catalog.resource_names(DDS)
	if not check(not names.is_empty(), "Missing installed DDS"): return false
	var name: String = names[0]
	var bif: Variant = catalog.texture_location(name, DDS)
	if not check(bif is Array and bif.size() == 8 and bif[0] == 1 and bif[4] > 0 and bif[7] == DDS,
			"Bad BIF location " + str(bif)): return false
	check(catalog.stats.reads == 0 and catalog.bif_index_build_count() == 1, "Location read a payload")
	check(catalog.texture_location("locmissing", DDS) == null, "Unexpected binding")
	var data := catalog.read_resource(name, DDS)
	if not check(data.size() == bif[4] and data.size() == bif[5], "BIF size mismatch"): return false
	var hak := scratch.path_join("input.hak")
	var loose := scratch.path_join("locfile.dds")
	if not check(write(hak, make_hak(data)) and catalog.mount_erf(hak, 4000000), "Cannot mount HAK"): return false
	var erf: Variant = catalog.texture_location("locfile", DDS)
	check(erf is Array and erf[0] == 2 and erf[3] == 224 and erf[4] == data.size() and
		catalog.resource_kind("locfile", DDS) == 3 and catalog.read_resource("locfile", DDS) == data,
		"Wrong HAK record")
	if not check(catalog.apply_resource_alias("S", DDS, "loc_alias", "locfile"), "Cannot set alias"): return false
	var old := catalog.fork()
	if not check(write(scratch.path_join("locbad.tga"), PackedByteArray([1, 0, 2])), "Cannot write malformed TGA"): return false
	if not check(write(scratch.path_join("locbad.mdl"), PackedByteArray([1, 0, 2])), "Cannot write malformed MDL"): return false
	var look := "#pragma cx_silhouette opacity 41\n#pragma cx_silhouette glow\n" + \
			"CxSilhouetteLook CxSilhouetteShade(CxSilhouetteSurface s) { return CxSilhouetteLook(vec3(0.12, 0.24, 0.46), 0.0); }\n"
	if not check(write(scratch.path_join("cx_silhouette.shd"), look.to_utf8_buffer()), "Cannot write silhouette"): return false
	if not check(write(loose, data) and catalog.mount_directory(scratch, 5000000, [DDS, 3, 2002, SHD]), "Cannot mount directory"): return false
	if not check(catalog.read_resource("cx_silhouette", SHD) == look.to_utf8_buffer(), "Missing loose silhouette"): return false
	var loc: Variant = catalog.texture_location("LOC_ALIAS", DDS)
	check(loc is Array and loc[0] == 3 and loc[2] == loose and loc[4] == -1 and
		catalog.resource_kind("loc_alias", DDS) == 2 and catalog.read_resource("loc_alias", DDS) == data,
		"Wrong loose record")
	check(old.texture_location("loc_alias", DDS) == erf, "Fork lost the original location")
	check(catalog.apply_resource_alias("S", DDS, "locfile", name) and
		catalog.texture_location("loc_alias", DDS) == loc and catalog.texture_location("locfile", DDS) == bif,
		"Alias was applied more than once")
	check(catalog.bif_index_build_count() == 1, "Repeated BIF index read")
	if session:
		var palettes := catalog.resource_names(6)
		if not check(palettes.size() >= 2, "Missing installed PLT files"): return false
		if not check(catalog.apply_resource_alias("S", 6, "locplt", palettes[0]) and
				catalog.apply_resource_alias("S", 6, "locsync", palettes[1]), "Cannot expose PLT fixtures"): return false
		var extension := "res://tools/alloy/alloy.gdextension"
		if not GDExtensionManager.is_extension_loaded(extension):
			if not check(GDExtensionManager.load_extension(extension) == GDExtensionManager.LOAD_STATUS_OK,
					"Cannot load the texture check extension"): return false
		var result: Variant = ClassDB.class_call_static(&"NwnAlloy", &"check_catalog", catalog)
		print("CX stock shader misses ", catalog.missing_stock.keys())
		if not check(result is String and result.is_empty(), "Native texture session " + str(result)): return false
		if not check(catalog.missing_stock.is_empty(), "Unresolved stock shader in world check"): return false
	if not check_cx(root, name, bif, catalog.resource_kind(name, DDS)): return false
	if not check_cx(root, name, erf, old.resource_kind("loc_alias", DDS)): return false
	if not check_cx(root, name, loc, catalog.resource_kind("loc_alias", DDS)): return false
	check(write(hak, PackedByteArray([1])) and old.texture_location("loc_alias", DDS) is String,
		"Truncated archive reported as a valid or missing location")
	# Native palette reads can legitimately touch more archives.
	var built := catalog.bif_index_build_count()
	check(catalog.texture_location(name, DDS) == bif and catalog.bif_index_build_count() == built,
		"Installed DDS index rebuilt after native reads")
	return not failed

func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 1 and (args.size() != 2 or args[1] not in ["shader-test", "startup-check", "session"]):
		quit(2)
		return
	var scratch := OS.get_user_data_dir().path_join("texture-location-" + str(OS.get_process_id()) + "-" + str(Time.get_ticks_usec()))
	if DirAccess.make_dir_absolute(scratch) != OK:
		quit(3)
		return
	var ok := run(args[0], scratch)
	for filename in ["locfile.dds", "locbad.tga", "locbad.mdl", "cx_silhouette.shd", "input.hak"]:
		var path: String = scratch.path_join(filename)
		if FileAccess.file_exists(path): check(DirAccess.remove_absolute(path) == OK, "Fixture cleanup")
	check(DirAccess.remove_absolute(scratch) == OK, "Scratch cleanup")
	if ok and not failed: print("CX file facts passed for installed BIF, HAK, loose, alias, fork and truncation.")
	quit(0 if ok and not failed else 1)
