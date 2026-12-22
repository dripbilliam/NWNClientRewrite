extends SceneTree

const Appearance := preload("res://systems/native_data/creature_appearance.gd")
const Items := preload("res://systems/native_data/item_appearance.gd")
const Stream := preload("res://systems/native_render/creature_stream.gd")
const Catalog := preload("res://systems/native_data/resource_catalog.gd")

var _failed := false

func _check(value: bool, label: String) -> bool:
	if not value:
		_failed = true
		push_error("Alloy PLT test failed — " + label)
	return value

func _rules() -> Dictionary:
	var parts := []
	var columns := ["Cost", "AC"]
	var robe := {}
	for i in 19:
		parts.append({"MDLNAME":"part%d" % i,"NODENAME":"anchor%d" % i})
		columns.append("hide%d" % i)
		robe[columns.back()] = "0"
	return {
		"appearance":{"orderedRows":[{"MODELTYPE":"P","RACE":"H"}]},
		"racialtypes":{"orderedRows":[{"Appearance":"0"}]},
		"gender":{"orderedRows":[{"GENDER":"M"}]},
		"phenotype":{"orderedRows":[{"DefaultPhenoType":"0"}]},
		"capart":{"orderedRows":parts},
		"parts_robe":{"columns":columns,"orderedRows":[{},{},{},robe]},
		"cloakmodel":{"orderedRows":[{},{"MODEL":"1","TEXTURE":"2"}]},
		"baseitems":{"orderedRows":[{"ModelType":"1","ItemClass":"helmet","DefaultModel":"helm"}]}
	}

func _creature() -> Dictionary:
	var parts := []
	var overrides := []
	for i in 19:
		parts.append(7 if i < 18 else 3)
		overrides.append([255,255,255,255,255,255])
	overrides[1] = [0,254,255,253,13,255]
	var armor := {"modelType":3,"parts":parts,"colors":[10,20,30,40,50,255],"partColors":overrides}
	var appearance := {"appearance":0,"head":1,"skin":255,"hair":19,"tattoo1":0,"tattoo2":255,
		"equipment":[{"slot":2,"item":armor}]}
	return {"objectType":5,"id":1,"appearance":appearance,"replicated":{"position":[0,0,0]}}

func _check_native_rows() -> void:
	var tables := _rules()
	var object := _creature()
	object.appearance.equipment.append({"slot":64,"item":{"parts":[1],"colors":[0,1,2,3,4,255]}})
	var before := object.duplicate(true)
	var planner := Appearance.new()
	var plan := planner.plan(object, tables, true, true)
	if not _check(plan.get("parts", []).size() == 20 and plan.attachments.size() == 1, "complete modular body " + planner.failure): return
	_check(plan.get("plt_rows") == [255,275,562,1023,1054,1064,1290,1300,1536,1791], "full root scheme")
	_check(plan.parts[0].get("plt_rows") == plan.plt_rows, "bare head")
	_check(plan.parts[1].get("plt_rows") == [255,275,562,767,1054,1064,1290,1300,1536,1791], "worn metal bank")
	_check(plan.parts[2].get("plt_rows") == [255,275,525,767,1054,1277,1280,1534,1536,1791], "part inheritance")
	_check(plan.attachments[0].get("plt_rows") == [255,275,516,767,1026,1027,1280,1281,1536,1791], "worn cloak")
	for piece: Dictionary in plan.parts + plan.attachments:
		_check(not piece.has("paletteColors") and not piece.has("metalPalette"), "no legacy palette alongside native rows")
	var normal := planner.plan(object, tables)
	_check(normal.parts[2].paletteColors == [255,19,13,255,30,253,0,254,0,255] and normal.parts[2].metalPalette == "pal_armor01" and not normal.has("plt_rows"), "separate Godot plan")
	_check(object == before, "replicated data unchanged")
	var item := {"baseItem":0,"parts":[7],"colors":[10,20,30,40,50,255]}
	var items := Items.new()
	_check(items.plan(item,tables,true).get("plt_rows") == [0,256,562,1023,1054,1064,1290,1300,1536,1536], "world item rows")
	_check(items.plan(item,tables).palette == [0,0,50,255,30,40,10,20,0,0], "Godot item colors")
	item.colors[0] = 256
	_check(items.plan(item,tables,true).is_empty() and not items.failure.is_empty(), "item index cannot spill into another bank")
	object.appearance.equipment[0].item.partColors[1][2] = -1
	_check(planner.plan(object,tables,true,true).is_empty() and not planner.failure.is_empty(), "reject invalid part dye")

# Exercise the same body inputs with a declared cloak, an intentionally
# invisible table row, a missing model, and the ordinary cloak preference.
func _check_dressing() -> void:
	var planner := Appearance.new()
	var tables := _rules()
	var actor := _creature()
	var parts: Array = actor.appearance.equipment[0].item.parts
	parts.fill(0)
	parts[14] = 7
	parts[15] = 7
	var row: Dictionary = tables.cloakmodel.orderedRows[1]
	row.HIDESHOR = "1"
	row.HIDESHOL = "1"
	var catalog := Catalog.new()
	var inputs := {}
	for key in ["pmh0:2002", "pmh0_head001:2002", "pmh0_part14007:2002", "pmh0_part15007:2002",
			"pmh0_cloak_001:2002", "cloak_002:6"]:
		inputs[key] = {"identity":key, "bytes":PackedByteArray([1])}
	catalog.install_development_entries(inputs)
	var admitted := Appearance.body_pieces(planner.plan(actor, tables, true, true), true)
	if not _check(admitted.size() == 4, "root, head and both shoulders"): return
	var prior := admitted.duplicate(true)
	var original := actor.duplicate(true)
	var empty := PackedInt32Array()
	var dyes := PackedInt32Array([0, 1, 2, 3, 4, 255])
	var worn := planner.armored_models(actor, tables, catalog, admitted, empty, empty, empty, 1, dyes, true)
	if not _check(worn.size() == 3, "only admitted cloak covers shoulders " + planner.failure): return
	_check(worn[2].model == "pmh0_cloak_001" and worn[2].bitmap == "cloak_002" and worn[2].nativeVisualScope == 243, "separate cloak model and palette")
	_check(worn[2].follow and worn[2].anchor == "" and worn[2].parent_model == 0 and not worn[2].get("graft", false), "cloak follows root")
	_check(worn[2].plt_rows == [255,275,516,767,1026,1027,1280,1281,1536,1791], "cloak preview palette")
	for test in [["1", false], ["0", true], ["2", true]]:
		row.MODEL = test[0]
		var intact := planner.armored_models(actor, tables, catalog, admitted, empty, empty, empty, 1, dyes, test[1])
		_check(intact.size() == 4 and intact[2].partIndex == 14 and intact[3].partIndex == 15, "unavailable cloak preserves shoulders")
		_check(planner.warnings.is_empty() == (test[0] != "2"), "only missing model warns")
	_check(planner.armored_models(actor, tables, catalog, admitted, empty, empty, empty, 1, empty, true).is_empty() and not planner.failure.is_empty(), "reject missing cloak dyes")
	_check(original == actor and admitted == prior, "world outfit and admission remain untouched")

func _check_stream() -> void:
	var world := Node3D.new()
	world.set_meta(&"alloy_world_output", true)
	var stream := Stream.new()
	stream.admission_parent = world
	stream.tables = _rules()
	stream.catalog = Catalog.new()
	var sources := {}
	for key in ["pmh0:2002", "pmh0_head001:2002", "pmh0_head001:6", "pmh0_head001:3",
			"pmh0_part0007:2002", "pmh0_part0007:6", "pmh0_part0007:3",
			"pmh0_part1007:2002", "pmh0_part1007:6", "helmet_007:2002", "helmet_007:6"]:
		sources[key] = {"identity":key, "bytes":PackedByteArray([1])}
	stream.catalog.install_development_entries(sources)
	stream.assets = Stream.Assets.new()
	stream.add_child(stream.assets)
	stream.assets.configure(stream.catalog)
	var object := _creature()
	object.appearance.equipment[0].item.parts.fill(0)
	object.appearance.equipment[0].item.parts[0] = 7
	object.appearance.equipment[0].item.parts[1] = 7
	stream._plan_object(object)
	object.id = 2
	object.appearance.skin = 99
	stream._plan_object(object)
	if _check(stream.plans.size() == 2 and stream.plans[0].pieces.size() == 4, "stream plans " + str(stream.stats.errors)):
		var pieces: Array = stream.plans[0].pieces
		_check(pieces[0].plt_rows[0] == 255 and stream.plans[1].pieces[0].plt_rows[0] == 99, "distinct wearers keep their root rows")
		_check(stream.model_specs.size() == 4, "one gameplay model per resource across dyes")
		for spec: Dictionary in stream.model_specs.values():
			_check(spec.options == {"relevant_tracks":true,"alloy_actor_materials":true}, "material-free request")
		_check(pieces[1].bitmap == "pmh0_head001" and pieces[1].is_plt, "head PLT precedence")
		_check(pieces[2].bitmap == "pmh0_part0007" and not pieces[2].is_plt, "worn raster precedence")
		_check(pieces[3].bitmap == "pmh0_part1007" and pieces[3].is_plt, "worn PLT")
	var helmet := {"baseItem":0,"parts":[7],"colors":[10,20,30,40,50,255]}
	var equipped := stream.item_descriptors(helmet, "head_g")
	_check(equipped.size() == 1 and equipped[0].get("itemPalette") == "helmet_007" and equipped[0].plt_rows[3] == 1023, "named item, no node indices")
	stream.capture_preview_model_ticket = true
	var preview := stream.item_descriptors(helmet, "head_g")
	_check(preview.size() == 1 and preview[0].paletteColors[3] == 255 and not preview[0].has("plt_rows"), "preview independence")
	stream.free()
	world.free()

# Run against the unmodified full master rows when the local capture is available.
func _captured_rows() -> int:
	var path := ProjectSettings.globalize_path("res://").path_join("../backups/animations/native-robe-part-plan-v1.json")
	if not FileAccess.file_exists(path): return 0
	var saved: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if not _check(saved is Dictionary and saved.get("palettes", []).size() == 8, "saved robe cases"): return 0
	var total := 0
	var tables := _rules()
	for sample: Dictionary in saved.palettes:
		var object := _creature()
		var a: Dictionary = object.appearance
		var armor: Dictionary = a.equipment[0].item
		armor.colors = sample.base
		armor.partColors = sample.overrides
		for key in ["skin","hair","tattoo1","tattoo2"]: a[key] = sample[key]
		var plan := Appearance.new().plan(object, tables, true, true)
		for part: Dictionary in plan.get("parts", []):
			if not part.has("partIndex"): continue
			var expected := PackedInt32Array(sample.palettes[part.partIndex])
			if not _check(PackedInt32Array(part.plt_rows) == expected, "captured scheme %d" % total): return total
			total += 1
	_check(total == 152, "all 152 captured schemes")
	return total

func _initialize() -> void:
	_check_native_rows()
	_check_dressing()
	_check_stream()
	var captured := _captured_rows()
	if not _failed: print("Alloy palette inputs verified with %d captured schemes" % captured)
	quit(1 if _failed else 0)
