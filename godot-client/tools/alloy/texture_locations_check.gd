extends SceneTree

const Catalog := preload("res://systems/native_data/resource_catalog.gd")
const DDS := 2033
const SHD := 2069

class ShaderCatalog extends Catalog:
	var missing_stock: Dictionary = {}
	var private_visits: Dictionary = {}

	# The extension holds one catalog for both SessionCatalog owners. Each
	# private visit looks up bindings in its own independently mounted fork.
	func _binding(name: String, type: int) -> Dictionary:
		if not private_visits.is_empty():
			var visit: Variant = private_visits.get(OS.get_environment("NWNANALOG_CHECK_PRIVATE_VISIT"))
			if visit != null: return visit._binding(name, type)
		return super._binding(name, type)

	func texture_location(name: String, type: int) -> Variant:
		var location: Variant = super.texture_location(name, type)
		# cx_* names are optional overrides of Alloy's own stages and libraries.
		if type == SHD and location == null and not name.begins_with("cx_"):
			missing_stock[name] = true
		return location

var failed := false
var retired_audio: Array[WeakRef] = []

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
	if args.size() == 1 or args[1] in ["session", "session-model"]: return true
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

func check_area_turns() -> bool:
	const Directions = preload("res://systems/native_data/area_light_directions.gd")
	const CX := &"NwnAlloy"
	if not check(ClassDB.class_call_static(CX, &"area_clock_version") == 18
			and not ClassDB.class_has_method(CX, &"area_palette")
			and not ClassDB.class_has_method(CX, &"area_lights")
			and not ClassDB.class_has_method(CX, &"area_fog"), "Old light inputs still reachable"): return false
	var clock := {"ready":true, "source":"native-primary-world-snapshot-v1", "frame":1,
			"now_day":1, "now_ms":1439500, "day_length":1440000}
	var lights := Directions.new()
	if not check(lights.stage(1, Vector3.RIGHT, Vector3.LEFT, 2.0)
			and lights.stage(0, Vector3.ZERO, Vector3.BACK, 2.0), "Unable to stage area light turns"): return false
	lights.advance(clock)
	clock.merge({"frame":2, "now_day":2, "now_ms":500}, true)
	lights.advance(clock)
	if not check(lights.failure.is_empty() and lights.pending()
			and lights.get_direction(1, Vector3.ZERO) == Vector3.LEFT
			and lights.get_direction(0, Vector3.ZERO) == Vector3.BACK, "CX opposite or zero turn " + lights.failure): return false
	if not check(lights.stage(0, Vector3.ZERO, Vector3.UP, 1.0), "Cannot retarget the moon"): return false
	clock.now_ms = 1000
	lights.advance(clock)
	if not check(lights.get_direction(0, Vector3.ZERO) == Vector3.BACK, "Advanced a second time this frame"): return false
	clock.frame = 3
	lights.advance(clock)
	if not check(lights.get_direction(0, Vector3.ZERO).is_equal_approx(Vector3(0,1,1).normalized()),
			"CX direction midpoint"): return false
	clock.merge({"frame":4, "now_ms":1500}, true)
	lights.advance(clock)
	if not check(not lights.pending() and lights.get_direction(0, Vector3.ZERO) == Vector3.UP
			and ClassDB.class_call_static(CX, &"area_light_turn", Vector3.UP, Vector3.RIGHT, -0.5) is String,
			"Area direction release or invalid progress"): return false
	print("CX area turns verified across midnight with legacy color inputs disconnected")
	return true

# Each physical, transformed light is admitted four times across the append,
# removal, redress and actor replacement checks. Bind fresh readers each time.
func send_mirror_inputs() -> Array[WeakRef]:
	const TransformInputs = preload("res://systems/native_data/effect_transform.gd")
	var samples: Variant = JSON.parse_string(FileAccess.get_file_as_string(OS.get_environment("NWNANALOG_CHECK_SOURCES")))
	var owners: Array[WeakRef] = []
	for record in samples[4]:
		if record[10] == null: continue
		for admission in 4:
			var reader := TransformInputs.curves(record[10])
			var declaration: PackedByteArray = record[8].hex_decode()
			if not check(reader != null and declaration.size() == 640, "Physical transform missing"): return []
			if not check(ClassDB.class_call_static(&"NwnAlloy", &"effect_curves", 2, int(record[0]),
					declaration, reader).is_empty(), "Mirror reader handoff failed"): return []
			owners.append(weakref(reader))
	return owners

func send_light_inputs() -> Array[WeakRef]:
	const TransformInputs = preload("res://systems/native_data/effect_transform.gd")
	var channels := []
	for value in [2.2, 1.0, 1.0, 90.0, 0.0, 0.0, 0.0, 0.0, 1.5, 1.25]:
		channels.append({"value":value})
	# One in-flight channel keeps CX sampling the live reader during composition.
	channels[1] = {"value":1.0, "target":0.5, "duration":1, "parameter":600.0}
	var owners: Array[WeakRef] = []
	for serial in range(1, 7):
		channels[0].value = 2.2 if serial % 2 else 1.75
		var input: Variant = TransformInputs.model_input(channels, Callable())
		if not check(input is Array, "Missing native effect inputs"): break
		owners.append(weakref(input[1]))
		if not check(ClassDB.class_call_static(&"NwnAlloy", &"effect_curves", 1, serial,
				input[0], input[1]).is_empty(), "Effect curve handoff failed"): break
	return owners

# Test only. Exercise the same equipment tables and attachment producer as
# cx_chat on the installed pose subject and the server appearance rows.
func send_hand_inputs(catalog) -> bool:
	const Stream = preload("res://systems/native_render/creature_stream.gd")
	const Items = preload("res://systems/native_data/item_appearance.gd")
	var parser := preload("res://systems/native_data/two_da.gd").new()
	var tables := {}
	for name in Stream.ACTOR_RULE_TABLES:
		tables[name] = parser.parse(catalog.get_resource(name, 2017).get_string_from_ascii())
		if not check(parser.failure.is_empty(), "Missing equipment table " + name): return false
	var planner := Stream.Appearance.new()
	var hands := {}
	const Lookup = preload("res://systems/native_data/animation_lookup.gd")
	var lookup := Lookup.new()
	for appearance in [3, 6, 16, 127, 179]:
		var row := planner.row(tables, "appearance", appearance)
		if not check(not row.is_empty(), "Missing equipment appearance"): return false
		var actor := Stream.Appearance.blank_appearance(appearance)
		var blank := planner.blank_body(appearance, tables, catalog)
		var idle := lookup.name_for(0, lookup.appearance_context(appearance, tables))
		if not check(not blank.is_empty() and not idle.is_empty(), "Missing installed body or idle for " + str(appearance)): return false
		var pieces := planner.armored_models(null, tables, catalog, [], PackedInt32Array(), PackedInt32Array(),
				PackedInt32Array(), -1, PackedInt32Array(), true, appearance)
		if not check(pieces.size() == 1 and pieces[0].model == blank, "Unexpected appearance root"): return false
		hands[str(appearance)] = {"body":blank, "idle":idle, "rows":pieces[0].plt_rows}
		var helm := Stream.helmet_attachment(actor, row, planner)
		helm.kind = Items.model_type_of(planner.row(tables, "baseitems", 17))
		helm.colors = [1, 2, 3, 4, 5, 6]
		helm.rows = Items.master_palette_rows(helm.kind, helm.colors)
		hands["%d/1/17" % appearance] = helm
		for base_item in [1, 57]:
			var kind := Items.model_type_of(planner.row(tables, "baseitems", base_item))
			if not check(kind >= 0, "Missing equipment row"): return false
			for slot in [16, 32]:
				var data := Stream.hand_attachment(row, planner, slot, base_item)
				data.colors = [1, 1, 1, 1, 1, 1]
				data.rows = Items.master_palette_rows(kind, data.colors)
				data.kind = kind
				hands["%d/%d/%d" % [appearance, slot, base_item]] = data
	const Visual = preload("res://systems/native_data/bic_visual.gd")
	var record := preload("res://systems/native_data/gff_document.gd").new().parse(catalog.get_resource("nw_aarcl001", 2025), "UTI ")
	if not check(record.has("root") and record.root.get("BaseItem") == 16, "Missing installed chest"): return false
	var words := PackedInt32Array()
	var colors := PackedInt32Array()
	for key in Visual.ARMOR: words.append(Visual.extended(record.root, record.field_types[0], key))
	for key in Visual.COLORS: colors.append(Visual.read(record.root, record.field_types[0], key, 0))
	var channels := PackedInt32Array()
	channels.resize(words.size() * colors.size())
	channels.fill(255)
	var worn := planner.armored_models(null, tables, catalog, [], words, colors, channels, -1, PackedInt32Array(), true, 6)
	if not check(worn.size() > 1 and worn[0].model == hands["6"].body, "Missing installed armor: " + planner.failure): return false
	hands["armor"] = {"base":record.root.BaseItem, "parts":Array(words), "colors":Array(colors), "models":worn}
	var cape := preload("res://systems/native_data/gff_document.gd").new().parse(catalog.get_resource("x2_it_mcloak001", 2025), "UTI ")
	if not check(cape.has("root") and cape.root.get("BaseItem") == 80, "Missing installed cloak"): return false
	var cloak_row := Visual.extended(cape.root, cape.field_types[0], "ModelPart1")
	var cloak_colors := PackedInt32Array()
	for key in Visual.COLORS: cloak_colors.append(Visual.read(cape.root, cape.field_types[0], key, 0))
	var bare := planner.armored_models(null, tables, catalog, [], PackedInt32Array(), PackedInt32Array(),
			PackedInt32Array(), cloak_row, cloak_colors, true, 6)
	var together := planner.armored_models(null, tables, catalog, [], words, colors, channels, cloak_row, cloak_colors, true, 6)
	if not check(bare.size() == 2 and bare[1].model == "pmh0_cloak_002" and bare[1].bitmap == "cloak_002" \
			and together.size() == worn.size() - 1 and together.back().model == bare[1].model,
			"Unexpected installed cloak: " + planner.failure): return false
	hands["cloak"] = {"base":cape.root.BaseItem, "row":cloak_row, "colors":Array(cloak_colors), "models":bare, "together":together}
	# The halfling cloak from equipment_gameplay_check names a missing base map.
	var halfling := planner.armored_models(null, tables, catalog, [], PackedInt32Array(), PackedInt32Array(),
			PackedInt32Array(), 2, cloak_colors, true, 3)
	if not check(halfling.size() == 2 and halfling[1].model == "pma0_cloak_001" and halfling[1].bitmap == "cloak_010",
			"Unexpected halfling cloak: " + planner.failure): return false
	hands["halfling"] = {"row":2, "colors":Array(cloak_colors), "models":halfling}
	# Change only the torso's first material for the server look check.
	channels[7 * 6] = 42
	var dyed := planner.armored_models(null, tables, catalog, [], words, colors, channels, -1, PackedInt32Array(), true, 6)
	if not check(dyed.size() == worn.size() and dyed[8].partIndex == 7, "Unexpected dyed armor"): return false
	hands.armor.channels = Array(channels)
	hands.armor.dyed = dyed
	# This blueprint has an absent belt between its chest and shoulders.
	const Bar = preload("res://tools/alloy/quickbar_icons.gd")
	for name in ["capart", "parts_robe"]:
		tables[name] = parser.parse(catalog.get_resource(name, 2017).get_string_from_ascii())
		if not check(parser.failure.is_empty(), "Missing armor table " + name): return false
	var ui := {"text":{"tables":tables}, "catalog":catalog}
	# Send CX the same source fields the live look callback returns.
	var helm_words := PackedInt32Array()
	helm_words.resize(19)
	helm_words[0] = 1
	var icon_helm := {"baseItem":17, "parts":Array(helm_words), "colors":[1,2,3,4,5,6]}
	var primary: Variant = Bar.look_icon(ui, icon_helm, 0)
	if not check(primary is Array and primary.size() == 5 and primary[3] == ["ihelm_001"], "Missing installed look helmet"): return false
	hands["look_helm"] = {"kind":primary[0], "width":primary[1], "height":primary[2], "names":primary[3], "rows":Array(primary[4])}
	icon_helm.parts[0] = 999
	if not check(Bar.look_icon(ui, icon_helm, 0) == [], "Missing look should go to CX"): return false
	for base_id in tables.baseitems.orderedRows.size():
		var base_row: Dictionary = tables.baseitems.orderedRows[base_id]
		var default_name := str(base_row.get("DefaultIcon", "")).to_lower()
		if default_name in ["", "****"] or not catalog.has_resource(default_name, 3): continue
		if int(str(base_row.get("ModelType", "-1"))) != 0 or not str(base_row.get("EquipableSlots", "")).begins_with("0x"): continue
		icon_helm.baseItem = base_id
		if Bar.look_icon(ui, icon_helm, 0) == []:
			hands["look_default"] = {"base":base_id, "name":default_name}
			break
	if not check(hands.has("look_default"), "No installed default icon row"): return false
	var item := {"baseItem":record.root.BaseItem, "parts":Array(words), "colors":Array(colors)}
	for state in ["installed", "tinted", "missing"]:
		if state == "tinted":
			item.partColors = {7:Array(channels.slice(42, 48)), 8:[33], 15:[17], 14:[29]}
		if state == "missing":
			for part in [6, 7, 8, 14, 15]: item.parts[part] = 999
		var icon: Variant = Bar.item_icon(ui, item, 0)
		if not check(icon is Dictionary and icon.names.size() == 5 and icon.rows.size() == 50, "Expected unfiltered CX armor " + state): return false
		var look: Variant = Bar.look_icon(ui, item, 77)
		if not check(look == [icon.kind, icon.width, icon.height, icon.names, icon.rows], "Unequal appearance and player armor sources"): return false
		var found: Array = icon.names.map(func(n): return catalog.has_resource(n, 6))
		if not check(found == ([false, false, false, false, false] if state == "missing" else [true, true, false, true, true]), "Unexpected installed armor hole"): return false
		hands.armor[state] = icon
	# The real visual producer receives previously admitted row/scope pairs.
	for name in ["visualeffects", "progfx"]:
		tables[name] = parser.parse(catalog.get_resource(name, 2017).get_string_from_ascii())
		if not check(parser.failure.is_empty(), "Missing preview table " + name): return false
	var loader := preload("res://systems/native_data/visual_definition.gd").new()
	var fx := {"rows":tables.visualeffects.orderedRows.size()}
	for appearance in [6, 16]:
		var prior := PackedInt32Array()
		for visual in [175, 247, 243, 153]:
			var output: Variant = loader.preview(appearance, visual, true, tables, {"quality64":1, "violence40":2}, prior)
			if visual == 247:
				if not check(output is int and output == -1, "Expected a world-only effect"): return false
				fx["%d/%d" % [appearance, visual]] = output
				continue
			if not check(output is Array and output.size() == 14, "Missing listed preview light"): return false
			var light: Array = output[13]
			light[8] = Array(light[8])
			fx["%d/%d" % [appearance, visual]] = {"light":light, "prior":Array(prior)}
			prior.append(visual)
			prior.append(light[7])
	for visual in [351, 465]:
		var skin: Variant = loader.preview(6, visual, true, tables, {"quality64":1, "violence40":2})
		if not check(skin is Array and skin.size() == 13 and not str(skin[10]).is_empty(),
				"Missing installed actor texture for " + str(visual)): return false
		fx[str(visual)] = skin[10]
	hands["effects"] = fx
	OS.set_environment("NWNANALOG_CHECK_HANDS", JSON.stringify(hands))
	return OS.has_environment("NWNANALOG_CHECK_HANDS")

func mount_private_visits(catalog: ShaderCatalog, path: String) -> bool:
	var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if not check(data is Dictionary and data.get("visits") is Array and data.visits.size() == 2,
			"Expected two private NWSync visits"): return false
	var prior := ""
	for index in 2:
		var input: Variant = data.visits[index]
		if not check(input is Dictionary and input.get("nativeDirectory") == "" and input.get("helper") == "" and
				input.get("hash") is String and input.hash != prior and input.get("cacheDirectory") is String and
				input.get("storeDirectory") is String and input.storeDirectory.is_absolute_path(),
				"Invalid private NWSync visit"): return false
		var visit := catalog.fork()
		if not check(visit.mount_nwsync(input.hash, input.cacheDirectory, "", "", 40000000, "", input.storeDirectory),
				"Cannot mount private NWSync visit"): return false
		var loc: Variant = visit.texture_location("gd_sync_icon", 3)
		if not check(loc is Array and loc.size() == 10 and loc[0] == 5 and loc[2] == "gd_sync_icon" and
				loc[7] == 3 and loc[8] == input.hash and str(loc[9]).simplify_path() == input.storeDirectory.simplify_path(),
				"Missing private NWSync icon location"): return false
		catalog.private_visits["A" if index == 0 else "B"] = visit
		prior = input.hash
	return true

func mount_loading_art(catalog: ShaderCatalog, store: String) -> bool:
	var manifest := OS.get_environment("NWNANALOG_CHECK_NWSYNC_MANIFEST")
	var helper := OS.get_environment("NWNANALOG_CHECK_NWSYNC_HELPER")
	var cache := OS.get_environment("NWNANALOG_CHECK_NWSYNC_CACHE")
	if not check(not manifest.is_empty() and not helper.is_empty() and not cache.is_empty(),
			"Missing installed NWSync artwork check inputs"): return false
	# Preserve the BIF, archive and loose winners asserted by the rest of this fixture.
	if not check(catalog.mount_nwsync(manifest, cache, store, helper, 0),
			"Cannot mount the installed NWSync artwork catalog"): return false
	for art in ["ls_arelith", "ls_loader"]:
		var type := DDS if art == "ls_arelith" else 3
		var loc: Variant = catalog.texture_location(art, type)
		if not check(loc is Array and loc.size() == 10 and loc[0] == 5 and loc[2] == art and
				loc[7] == type and loc[8] == manifest and str(loc[9]).simplify_path() == store.simplify_path(),
				"Missing installed NWSync location for " + art): return false
	return true

func run(root: String, scratch: String) -> bool:
	var session := OS.get_cmdline_user_args().size() == 2 and OS.get_cmdline_user_args()[1] in ["session", "session-model"]
	var custom_weather := session and OS.get_cmdline_user_args()[1] == "session-model"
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
	if session and not custom_weather:
		# In the isolated catalog, provide an actual loose override ahead of
		# the stock white panel. CX owns selection, decoding and mean color.
		var flash := PackedByteArray([0,0,2,0,0,0,0,0,0,0,0,0,4,0,4,0,24,32])
		for i in 16: flash.append_array(PackedByteArray([32,255,0]))
		if not check(write(scratch.path_join("gui_lightning.tga"), flash), "Cannot write lightning panel"): return false
	if custom_weather:
		# Replace just the lightning model for rain with the installed brazier.
		# Use nonnumeric and duplicate row labels to expose indexing by label.
		var rows := "2DA V2.0\n\nLabel Model Animation mOdElLightning FadeTime\n" + \
				"5 Clear **** **** **** ****\nrain Rain fx_rain rain plc_i05 6000\n5 Snow fx_snow snow fx_lightning01 6000\n"
		if not check(write(scratch.path_join("weathertypes.2da"), rows.to_ascii_buffer()), "Cannot write weather table"): return false
	if not check(write(loose, data) and catalog.mount_directory(scratch, 5000000, [DDS, 3, 2002, SHD, 2017]), "Cannot mount directory"): return false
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
	if custom_weather:
		# WAVs come from another archive. Finish the one-index DDS check first.
		if not check(write(scratch.path_join("gui_open.wav"), catalog.read_resource("gui_close", 4)), "Cannot stage a WAV override"): return false
		if not check(catalog.mount_directory(scratch, 5000000, [4]), "Cannot mount the WAV override"): return false
	if session:
		if not OS.get_environment("NWNANALOG_CHECK_CHILD").is_empty():
			var module := OS.get_environment("NWNANALOG_NUI_MODULE")
			if not check(not module.is_empty() and catalog.mount_erf(module, 4000000),
					"Cannot mount NUI module " + catalog.failure): return false
		if OS.get_environment("NWNANALOG_CHECK_MISSING_NOISE") == "1":
			if not check(catalog.raster_type("solid_noise") != 0, "Missing installed noise"): return false
			for type in Catalog.RASTER_FORMAT_ORDER:
				if not check(catalog.apply_resource_alias("S", type, "solid_noise", "absent_noise_042"),
						"Cannot hide noise in test catalog"): return false
			if not check(catalog.raster_type("solid_noise") == 0, "Unmasked water noise"): return false
		var palettes := catalog.resource_names(6)
		if not check(palettes.size() >= 2, "Missing installed PLT files"): return false
		if not check(catalog.apply_resource_alias("S", 6, "locplt", palettes[0]) and
				catalog.apply_resource_alias("S", 6, "locsync", palettes[1]), "Cannot expose PLT fixtures"): return false
		var extension := "res://tools/alloy/alloy.gdextension"
		if not GDExtensionManager.is_extension_loaded(extension):
			if not check(GDExtensionManager.load_extension(extension) == GDExtensionManager.LOAD_STATUS_OK,
					"Cannot load the texture check extension"): return false
		var curves: Array[WeakRef] = []
		var physical: Array[WeakRef] = []
		var device
		if ClassDB.class_has_method(&"NwnAlloy", &"weather_models"):
			var parser := preload("res://systems/native_data/two_da.gd").new()
			var table := parser.parse(catalog.get_resource("weathertypes", 2017).get_string_from_ascii())
			if not check(parser.failure.is_empty() and table.orderedRows.size() >= 3, "Missing installed weather table"): return false
			const Models := preload("res://systems/native_data/area_weather_models.gd")
			if custom_weather and not check(Models.column(table) == ["****", "plc_i05", "fx_lightning01"], "Weather row order changed"): return false
			if not check(not ClassDB.class_call_static(&"NwnAlloy", &"weather_models", 1, []).is_empty(), "Accepted empty column"): return false
			if not check(not ClassDB.class_call_static(&"NwnAlloy", &"weather_models", 1, [false]).is_empty(), "Accepted malformed cell"): return false
			if not check(Models.publish(1, table).is_empty(), "Unable to send the weather model column"): return false
			device = load("res://tools/alloy/storm_audio_check.gd").new()
			get_root().add_child(device)
			if not check(device.begin(catalog), "Unable to bind installed thunder samples"): return false
			if not check(send_hand_inputs(catalog), "Cannot prepare native hand inputs"): return false
			physical = send_mirror_inputs()
			if physical.size() != 8 or physical.any(func(ref: WeakRef) -> bool: return ref.get_ref() == null): return false
			curves = send_light_inputs()
			if curves.size() != 6 or curves.any(func(ref: WeakRef) -> bool: return ref.get_ref() == null): return false
		var result: Variant
		if ClassDB.class_has_method(&"NwnAlloy", &"check_catalog_menu"):
			var definition := preload("res://systems/native_data/area_definition.gd").new()
			var maps: Array[String] = []
			for set_name in ["tdc01", "tin01"]:
				var bytes: PackedByteArray = catalog.get_resource(set_name, 2013)
				var tileset := definition.parse_set(definition.Binary.new(bytes).text(0, bytes.size()))
				if not check(definition.failure.is_empty() and tileset.env_map.to_lower() == set_name + "__ref01"
						and catalog.raster_type(tileset.env_map) != 0, "Missing SET environment " + set_name): return false
				maps.append(tileset.env_map)
			if not check(catalog.raster_type("absent_map_025") == 0 and catalog.raster_type("chrome1") != 0,
					"Unexpected SET control resources"): return false
			var surfaces := preload("res://systems/native_data/two_da.gd").new()
			var materials := surfaces.parse(catalog.get_resource("surfacemat", 2017).get_string_from_ascii())
			var walk: Variant = preload("res://systems/native_render/stock_dm_scene_pick.gd").walk_mask(materials)
			if not check(surfaces.failure.is_empty() and walk is int and walk != 0, "Missing installed Walk mask"): return false
			# Isolated second catalog. Keep both installed maps and hide only the fallback.
			if custom_weather:
				for kind in Catalog.RASTER_FORMAT_ORDER:
					if not check(catalog.apply_resource_alias("S", kind, "chrome1", "absent_map_025"),
							"Cannot hide the SET fallback"): return false
				if not check(catalog.raster_type("chrome1") == 0, "SET fallback still present"): return false
			var portraits := preload("res://tools/alloy/stream_portraits.gd").installed(catalog)
			if not check(portraits.size() == 1024, "Missing installed streaming portraits"): return false
			var actions = preload("res://tools/alloy/menu_action_check.gd").new()
			if not check(actions.install(catalog, root), "Missing installed item actions"): return false
			var store := OS.get_environment("NWNANALOG_CHECK_NWSYNC_ROOT")
			var sync_art := not store.is_empty() and not custom_weather and OS.get_environment("NWNANALOG_CHECK_MISSING_NOISE") != "1"
			if sync_art and not mount_loading_art(catalog, store): return false
			var private_path := OS.get_environment("NWNANALOG_CHECK_PRIVATE_NWSYNC")
			if not private_path.is_empty() and not mount_private_visits(catalog, private_path): return false
			var target_source := preload("res://tools/alloy/cx_interact.gd").Source.new()
			var cursor := preload("res://tools/alloy/cursor_window.gd").new()
			var transitions: Array[bool] = []
			cursor.hardware_publisher = func(image: Image, shape: Input.CursorShape, _hotspot: Vector2) -> void:
				if shape == Input.CURSOR_ARROW: transitions.append(image != null and image.get_size() == Vector2i.ONE)
			if not check(cursor.open().is_empty(), "Cannot attach the CX cursor window"): return false
			OS.set_environment("NWNANALOG_TARGET_VIEW", str(target_source.get_instance_id()))
			OS.set_environment("NWNANALOG_STREAM_PORTRAITS", ",".join(portraits))
			OS.set_environment("NWNANALOG_CHECK_ENV_MAPS", JSON.stringify(maps))
			OS.set_environment("NWNANALOG_CHECK_NO_CHROME", "1" if custom_weather else "0")
			OS.set_environment("NWNANALOG_CHECK_WALK_MASK", str(walk))
			if sync_art: OS.set_environment("NWNANALOG_CHECK_NWSYNC_ART", "1")
			result = ClassDB.class_call_static(&"NwnAlloy", &"check_catalog_menu", catalog, actions)
			if sync_art: OS.unset_environment("NWNANALOG_CHECK_NWSYNC_ART")
			OS.unset_environment("NWNANALOG_CHECK_NO_CHROME")
			OS.unset_environment("NWNANALOG_CHECK_ENV_MAPS")
			OS.unset_environment("NWNANALOG_CHECK_WALK_MASK")
			OS.unset_environment("NWNANALOG_STREAM_PORTRAITS")
			OS.unset_environment("NWNANALOG_TARGET_VIEW")
			var closed := cursor.close()
			if not check(closed.is_empty(), "CX cursor release " + closed): return false
			if result is String and result.is_empty():
				if not check(transitions.size() == 24, "Unexpected CX window visibility " + str(transitions)): return false
				for index in transitions.size():
					if not check(transitions[index] == (index % 2 == 0), "Unpaired cursor visibility"): return false
				print("CX window visibility hides=12 restores=12 released=true")
		else:
			result = ClassDB.class_call_static(&"NwnAlloy", &"check_catalog", catalog)
		if not physical.is_empty():
			if not check(physical.all(func(ref: WeakRef) -> bool: return ref.get_ref() == null), "Retained mirror curves"): return false
			print("CX mirror curve owners released=", physical.size())
		if not curves.is_empty():
			if not check(curves.all(func(ref: WeakRef) -> bool: return ref.get_ref() == null), "Retained effect curves"): return false
			print("CX light input owners released=", curves.size())
		if is_instance_valid(device):
			check(device.finish(), "CX thunder playback")
			retired_audio.append_array(device.world_audio.retired_players)
			retired_audio.append_array(device.world_audio.retired_playback_refs)
			device.free()
		print("CX stock shader misses ", catalog.missing_stock.keys())
		if not check(result is String and result.is_empty(), "Native texture session " + str(result)): return false
		if not check(catalog.missing_stock.is_empty(), "Unresolved stock shader in world check"): return false
		if not check_area_turns(): return false
		if session and not check_drive_binding(): return false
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

func check_drive_binding() -> bool:
	var rows: Variant = JSON.parse_string(FileAccess.get_file_as_string(OS.get_environment("NWNANALOG_SPELL_PLAYERS")))
	if not check(rows is Array, "Missing installed drive inputs"): return false
	for row in rows:
		if not row.has("cameraActor"): continue
		var actor: Dictionary = row.cameraActor
		var player: Dictionary = row.targetObjects[0]
		if not check(actor.id == player.id, "Mismatched camera player"): return false
		var flags := int(player.replicated.field8D4)
		for enabled in [0, 1]:
			var allowed: Variant = ClassDB.class_call_static(&"NwnAlloy", &"cx_drive_permitted", int(actor.kind), flags, enabled)
			if not check(allowed is int and allowed == enabled, "CX drive permission " + str(allowed)): return false
		var invalid: Variant = ClassDB.class_call_static(&"NwnAlloy", &"cx_drive_permitted", int(actor.kind), 65536, 1)
		if not check(invalid is String and invalid.contains("Invalid drive permission"), "Invalid drive fields accepted"): return false
		var source: Array = actor.orientation
		var bearing: Variant = ClassDB.class_call_static(&"NwnAlloy", &"cx_drive_wire", Vector3(source[0], source[1], source[2]))
		if not check(bearing is Array and bearing.size() == 3 and bearing[0] is int and
				bearing[1] is float and bearing[2] is float and Vector2(bearing[1], bearing[2]).is_equal_approx(Vector2(source[0], source[1])),
				"Unexpected CX drive wire result " + str(bearing)): return false
		print("CX drive binding player=", int(actor.id), " allowed=0,1 overflow=refused heading=", bearing[0])
		return true
	return check(false, "No installed camera player")

func _initialize() -> void:
	_run_checks.call_deferred()

func _run_checks() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 1 and (args.size() != 2 or args[1] not in ["shader-test", "startup-check", "session", "session-model"]):
		quit(2)
		return
	var scratch := OS.get_user_data_dir().path_join("texture-location-" + str(OS.get_process_id()) + "-" + str(Time.get_ticks_usec()))
	if DirAccess.make_dir_absolute(scratch) != OK:
		quit(3)
		return
	var ok := run(args[0], scratch)
	if not retired_audio.is_empty():
		# The audio server may still be retiring a stopped voice when the
		# synchronous catalog test returns. Observe the actual weak owners.
		var count := retired_audio.size()
		for frame in 100:
			await process_frame
			retired_audio = retired_audio.filter(func(ref: WeakRef) -> bool: return ref.get_ref() != null)
			if retired_audio.is_empty(): break
		if check(count >= 6 and retired_audio.is_empty(), "Retained thunder player, stream or playback"):
			print("CX thunder player and stream owners released, weak references cleared=", count)
	for filename in ["locfile.dds", "locbad.tga", "locbad.mdl", "cx_silhouette.shd", "gui_lightning.tga", "weathertypes.2da", "gui_open.wav", "input.hak"]:
		var path: String = scratch.path_join(filename)
		if FileAccess.file_exists(path): check(DirAccess.remove_absolute(path) == OK, "Fixture cleanup")
	check(DirAccess.remove_absolute(scratch) == OK, "Scratch cleanup")
	if ok and not failed: print("CX file facts passed for installed BIF, HAK, loose, alias, fork and truncation.")
	quit(0 if ok and not failed else 1)
