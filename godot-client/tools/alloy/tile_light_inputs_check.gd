extends SceneTree

# Installed rules, the real area definition and both pre-placement paths.
# TileLightProbe covers the installed CX placements and subsequent updates.
const Catalog := preload("res://systems/native_data/resource_catalog.gd")
const Definition := preload("res://systems/native_data/area_definition.gd")
const Terrain := preload("res://systems/native_render/area_stream.gd")
const Model := preload("res://systems/native_render/model_instance.gd")
const Light := preload("res://systems/native_render/model_point_light.gd")
var _failed := false
var _completed := false

func _check(ok: bool, message: String) -> bool:
	if not ok:
		_failed = true
		push_error(message)
	return ok

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	var install := OS.get_environment("NWNANALOG_CATALOG_TEST_INSTALL")
	if DisplayServer.get_name() != "headless" or install.is_empty():
		push_error("Expected headless installed-catalog check")
		quit(1)
		return
	var catalog := Catalog.new()
	if _check(catalog.mount_install(install) and catalog.mount_erf(install.path_join("data/nwm/Chapter1.nwm"), 4000000), "installed catalog " + catalog.failure):
		catalog.build_resource_index()
		_verify(catalog)
		_check(_completed or _failed, "Tile-light test stopped before final control")
	if not _failed: print("Installed tile light inputs verified")
	quit(1 if _failed else 0)

func _verify(catalog: Catalog) -> void:
	var raw := catalog.get_resource("lightcolor", 2017)
	if not _check(catalog.failure.is_empty(), catalog.failure): return
	var table := Definition.TwoDA.new()
	var lights := table.parse(Definition.Binary.new(raw).text(0, raw.size()))
	if not _check(lights.get("orderedRows", []).size() > 1, "lightcolor.2da " + table.failure): return
	var colors := Definition.tile_main_colors([0,1], lights)
	if not _check(colors[0] != colors[1], "installed LightColor rows 0 and 1 should differ"): return
	var packet := {"tileset":"ttr01", "width":1, "height":2, "tiles":[
		{"fields":{"14":50,"18":0,"24":0,"28":1,"29":0,"2a":255,"2b":0}},
		{"fields":{"14":50,"18":0,"24":1,"28":1,"29":0,"2a":0,"2b":255}}]}
	var parser := Definition.new()
	var area := parser.load_network(catalog.fork(), packet, true)
	if not _check(not area.is_empty(), parser.failure): return
	var campaign := parser.load_original(catalog.fork(), "thepeninsula", true)
	if not _check(campaign.get("width") == 16 and campaign.get("height") == 12,
		"Chapter1.nwm/thepeninsula " + parser.failure): return
	var cell: Dictionary = campaign.tiles[190]
	if not _check(cell.tile_id == 210 and cell.orientation == 1 and cell.height == 1
		and cell.model == "tcn01_c01_03" and cell.main_lights == [4,27], "Chapter1 main-light fixture"): return
	var world := Node.new()
	world.set_meta(&"alloy_world_output", true)
	var native := Terrain.new()
	world.add_child(native)
	native.definition = campaign
	native.light_table = lights
	var initial := native._tile_colors(190)
	_check(initial[0] != initial[1] and native.apply_tile_light_changes(
		[{"x":14,"y":11,"main1":27,"main2":4}]).is_empty()
		and native._tile_colors(190) == [initial[1],initial[0]]
		and campaign.area.Tile_List[190].Tile_MainLight1 == 27 and cell.fields.Tile_MainLight2 == 4,
		"Chapter1 tile 190 main slots failed to exchange before placement")
	native.retire_scope()
	_check(native._tile_palettes.is_empty() and native.light_table.is_empty(), "palette survived retirement")
	native.definition = area
	_check(area.tiles[1].source_lights == [0,255], "wire bytes adjusted as ARE source rows")
	_check(native.apply_tile_light_changes([{"x":0,"y":1,"main1":0,"source2":17}]).is_empty(),
		"change before LightColor became available")
	native.light_table = lights
	var first := native._tile_colors(0)
	_check(native._tile_colors(1) == [colors[0],colors[0]], "pending cell lost first change")
	_check(native.apply_tile_light_changes([{"x":0,"y":1,"main2":1}]).is_empty()
		and native._tile_colors(1) == colors and is_same(first, native._tile_colors(0)),
		"modified a different placement of the same model")
	_check(area.network_area.tiles[1].fields["2b"] == 17 and area.tiles[1].fields.wire_fields["29"] == 1
		and area.area.Tile_List[1].Tile_MainLight2 == 1, "network tile fields diverged")
	_check(str(native._development_tile_plan(area.tiles[1].model).get("error", "")).contains("Alloy")
		and native._godot_tile_lights(1, null).is_empty(),
		"Alloy admitted Godot terrain replacement")
	native.close()
	_check(not native.apply_tile_light_changes([{"x":0,"y":1,"main1":1}]).is_empty(), "closed terrain accepted colors")
	world.free()

	# Original ARE source-light bytes use a one-based default and wrap at zero.
	var authored := parser.compose({"Width":1,"Height":1,
		"Tile_List":[{"Tile_ID":50, "Tile_SrcLight2":0}]}, area.tileset)
	if not _check(not authored.is_empty(), parser.failure): return
	_check(authored.tiles[0].source_lights == [0,255], "incorrect ARE source defaults")
	var ordinary := Terrain.new()
	ordinary.definition = authored
	ordinary.light_table = lights
	ordinary.use_terrain_batches = false
	var model := Model.new()
	ordinary.add_child(model)
	ordinary.instances[0] = model
	# A focused pair of named light Parts exercises the independent Godot
	# method. DensePerf's stock stream tile has no such fixture requirement.
	for slot in [1,2]:
		var part := Node3D.new()
		part.set_meta("native_part_name", str(authored.tiles[0].model) + "ml" + str(slot))
		model.add_child(part)
		model.parts.append(part)
		var lamp := Light.new()
		part.add_child(lamp)
		lamp.configure({"radius":1.0, "color":[0.25,0.25,0.25]})
	ordinary.diagnostics.tile_lights = [ordinary._godot_tile_lights(0, model)]
	_check(ordinary.apply_tile_light_changes([{"x":0,"y":0,"main2":1,"source1":255,"source2":6}]).is_empty(),
		"ordinary main update")
	var report: Dictionary = ordinary.diagnostics.tile_lights[0]
	_check(report.indices == [0,1] and report.lights[0].color == colors[0] and report.lights[1].color == colors[1]
		and report.lights[1].changed, "ordinary placed light update")
	_check(authored.area.Tile_List[0].Tile_SrcLight1 == 0 and authored.tiles[0].fields.Tile_SrcLight2 == 7,
		"incorrect original area source storage")
	ordinary.free()
	_completed = true
