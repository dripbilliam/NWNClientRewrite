extends "res://tools/alloy/tile_pixels_check.gd"

# exploration_receipts.mjs supplies the original session envelopes. The expected
# map accompanying each receipt is an oracle only, never an input to the client.
const LiveWorld := preload("res://systems/native_render/live_world.gd")
const Visibility := preload("res://systems/native_render/native_scene_visibility_runtime.gd")
const SessionClock := preload("res://systems/native_client_clock_runtime.gd")
const LABELS := ["initial", "revealed", "hidden", "reopened", "subset", "cleared"]

var gameplay_ui := preload("res://systems/native_gameplay_ui.gd").new()
var native_clock_runtime := SessionClock.new()
var world: LiveWorld
var epoch := 0
var closing := false
var session_connection := -1
var _visibility := Visibility.new()
var _clock_serial := 0

func native_text_connection() -> Variant:
	return session_connection if not closing else null

func _sample() -> int:
	return 100000

func _clock_event(event: Dictionary) -> void:
	_clock_serial += 1
	native_clock_runtime.receive({"kind":"native-clock-protocol", "connection":session_connection,
		"version":1, "serial":_clock_serial, "history":{"complete":true}, "event":event,
		"scope":{"generation":epoch, "areaId":world.area_id}})

func _observe(index: int, fogged: int, reveal: int, label: String) -> bool:
	var error: String = ClassDB.class_call_static(BACKEND, &"check_exploration", epoch, index, fogged, reveal)
	return _check(error.is_empty(), "%s area %d tile %d %s" % [label, epoch, index, error])

func _refuse(generation: int, index: int, fogged: int, label: String) -> bool:
	var error: String = ClassDB.class_call_static(BACKEND, &"set_fogged_by_war", generation, index, fogged)
	return _check(not error.is_empty(), "accepted " + label)

func _expect(receipt: Dictionary, gated: bool, published: bool) -> bool:
	var state := _visibility.snapshot()
	if not _check(state.pending == 0 and state.tile_count == receipt.states.size()
			and state.fog_available == published and world.terrain.alloy_exploration_bound == published
			and _visibility._fog == null and not world.terrain.tile_published.is_connected(_visibility._tile_signal)
			and not state.issues.has("native-draw-collected-tile-owner-unavailable/fog-kept-at-default1"),
			"wrong exploration owner for " + receipt.label + " " + str(state.issues)): return false
	for index in state.tile_count:
		var explored := int(receipt.states[index])
		if not _check(int(state.tiles[index]) == explored, "%s map tile %d" % [receipt.label, index]): return false
		if not published: continue
		# No CX update intervenes. Removing fog must not overwrite the reveal
		# value that CX zeroed when the tile was hidden.
		var fogged := int(gated and explored == 0)
		var reveal := int(not (gated and (index == 0 or receipt.label in ["subset", "cleared"])))
		if not _observe(index, fogged, reveal, receipt.label): return false
	return true

func _rejections(visit: Dictionary, data: Dictionary) -> bool:
	var last: Dictionary = visit.frames.back()
	var frame: Dictionary = visit.frames[1].frame.duplicate(true)
	frame.serial = int(last.frame.serial) + 1
	frame.connection = session_connection + 1
	if not _check(not _visibility.receive(frame), "wrong connection"): return false
	frame.connection = session_connection
	frame.generation = epoch - 1
	var before := _visibility.stats.duplicate()
	if not _check(_visibility.receive(frame), "queue stale area"): return false
	frame.generation = epoch
	frame.serial += 1
	frame.lifetime[1][2] += 1
	if not _check(_visibility.receive(frame), "queue stale disclosure"): return false
	frame.serial += 1
	frame.lifetime = visit.lifetime.duplicate(true)
	frame.change = {"mode":[false, false], "points":[{"x":0, "y":0, "state":true}, {"x":0, "y":1, "state":2}]}
	if not _check(_visibility.receive(frame), "queue malformed operation"): return false
	var accepted := _visibility.accepted_world(data)
	if not _check(accepted.available and accepted.bound and _visibility.stats.retired_events == before.retired_events + 2
			and _visibility.stats.accepted_events == before.accepted_events
			and _visibility.stats.unavailable > before.unavailable, "stale or malformed visibility operation"): return false
	return _expect(last, false, true)

func _exercise(visit: Dictionary) -> bool:
	var stream: AreaStream = world.terrain
	var gated := (int(visit.area.fields["8"]) & 3) != 0
	var data := {"area":visit.area, "controlledId":world.controlled_id, "objects":[], "removedObjectIds":[]}
	if not _check(visit.frames.size() == LABELS.size() and world.desired.has(world.controlled_id)
			and native_clock_runtime.diagnostics.unavailable == 0, "controlled area entry " + visit.name): return false
	for step in LABELS.size():
		var receipt: Dictionary = visit.frames[step]
		var count := int(_visibility.stats.accepted_events)
		if not _check(receipt.label == LABELS[step] and _visibility.receive(receipt.frame)
				and not _visibility.receive(receipt.frame), "receipt order " + LABELS[step]): return false
		var result := _visibility.accepted_world(data)
		if not _check(result.available and result.bound and _visibility.stats.accepted_events == count + 1,
				"accepted " + receipt.label + " " + str(result) + " " + str(_visibility.snapshot().issues)): return false
		if not _expect(receipt, gated, step > 2): return false
		if step != 2: continue
		# A real hidden tile is already in the received map before placement.
		if not _check(not _visibility.publish_alloy_exploration(world, epoch).is_empty(), "accepted unplaced map"): return false
		var error: String = ClassDB.class_call_static(BACKEND, &"grass_options", epoch, 0, 900.0, 225.0, 0.0, 0.0, 0)
		for i in stream.definition.tiles.size() + 1:
			if not error.is_empty() or stream.alloy_tiles_ready: break
			error = stream.publish_alloy_tiles(epoch)
		if not _check(error.is_empty() and stream.alloy_tiles_ready, "installed grid " + error): return false
		if not _check(not _visibility.publish_alloy_exploration(world, epoch - 1).is_empty(), "accepted stale map"): return false
		for i in stream.definition.tiles.size():
			if not _observe(i, 0, 1, "unbound"): return false
		error = _visibility.publish_alloy_exploration(world, epoch)
		if not _check(error.is_empty(), "bind received exploration " + error) or not _expect(receipt, gated, true): return false
		if not _refuse(epoch - 1, 0, 1, "stale generation") or not _refuse(epoch, -1, 1, "negative index") \
				or not _refuse(epoch, stream.definition.tiles.size(), 1, "outside grid") \
				or not _refuse(epoch, 0, 2, "invalid flag"): return false
		if not _expect(receipt, gated, true): return false
	return gated or _rejections(visit, data)

func _visit(catalog: Catalog, lights: Dictionary, visit: Dictionary, flags: int) -> bool:
	var parser := Definition.new()
	var definition := parser.load_original(catalog.fork(), visit.name, true)
	if not _check(definition.get("width") == visit.area.width and definition.get("height") == visit.area.height
			and definition.area.get("Flags") == flags and visit.area.fields["8"] == flags
			and visit.connection == session_connection, "installed " + visit.name + " ARE " + parser.failure): return false
	epoch = int(visit.generation)
	world = LiveWorld.new()
	world.set_meta(&"alloy_world_output", true)
	world.generation = epoch
	world.area_id = int(visit.area.id)
	world.catalog = catalog
	var stream := AreaStream.new()
	world.terrain = stream
	world.add_child(stream)
	stream.assets = AreaStream.Assets.new()
	stream.add_child(stream.assets)
	stream.assets.catalog = catalog
	stream.definition = definition
	stream.light_table = lights
	if _clock_serial == 0:
		_clock_event({"type":"begin", "constructionHistoryComplete":true})
		_clock_event({"type":"module-info", "minutesPerHour":5})
	_clock_event({"type":"client-area", "areaId":world.area_id})
	gameplay_ui.text.objects[int(visit.actorId)] = visit.actor
	world.receive_delta([visit.actor], [], int(visit.actorId))
	var verified := false
	var error := stream.begin_alloy_area(epoch, 0, false, true)
	if _check(error.is_empty(), "begin exploration area " + error):
		verified = _exercise(visit)
		world.retiring = true
		_check(not _visibility.publish_alloy_exploration(world, epoch).is_empty(), "accepted retiring area")
		if _call(&"retire"):
			var retired := _stats()
			_check_scene_retirement(retired)
			_check(retired.generation == -1 and retired.tiles == 0 and retired.presents == 0
					and retired.textureReferences == 0 and retired.modelRetirement.remaining == 0,
					"exploration survived retirement " + visit.name)
			_refuse(epoch, 0, 1, "retired generation")
	world.free()
	world = null
	return verified and not _failed

func _run_exploration(install: String) -> void:
	var path := ProjectSettings.globalize_path("res://../.cache/alloy-host/exploration_receipts.json").simplify_path()
	var source: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if not _check(source is Dictionary and source.moduleName == "Chapter1.nwm" and source.areas.size() == 2
			and source.areas[0].name == "map_m1s4f" and source.areas[1].name == "map_m1q3p001",
			"generate exploration_receipts.mjs inputs first"): return
	var catalog := Catalog.new()
	if not _check(catalog.mount_install(install) and catalog.mount_erf(install.path_join("data/nwm/Chapter1.nwm"), 4000000),
			"installed Chapter1 " + catalog.failure): return
	catalog.build_resource_index()
	var raw := catalog.get_resource("lightcolor", 2017)
	if not _check(catalog.failure.is_empty(), "LightColor.2da " + catalog.failure): return
	var table := Definition.TwoDA.new()
	var lights := table.parse(Definition.Binary.new(raw).text(0, raw.size()))
	if not _check(not lights.get("orderedRows", []).is_empty(), "LightColor rows " + table.failure): return
	session_connection = int(source.areas[0].connection)
	var clocks := SessionClock.Services.new()
	if not _check(clocks.construct_process(_sample, {"processConstructionKnown":true}).ready, "primary clock"): return
	native_clock_runtime.client = self
	native_clock_runtime.services = clocks
	native_clock_runtime.ready = true
	native_clock_runtime.prefix(0)
	if not _check(_visibility.configure(self, {"scope_current_is_pure":true}).available, "visibility runtime"): return
	if not GDExtensionManager.is_extension_loaded(EXTENSION):
		if not _check(GDExtensionManager.load_extension(EXTENSION) == GDExtensionManager.LOAD_STATUS_OK,
				"load Alloy extension"): return
	for method in [&"start_offscreen_check", &"begin_area", &"grass_options", &"grass_material", &"place_tile",
			&"set_fogged_by_war", &"check_exploration", &"stats", &"retire", &"shutdown"]:
		if not _check(ClassDB.class_has_method(BACKEND, method), "missing " + str(method)): return
	if not _call(&"start_offscreen_check"): return
	var verified := _visit(catalog, lights, source.areas[0], 3) and _visit(catalog, lights, source.areas[1], 0)
	_finished = _call(&"shutdown") and verified and not _failed

func _initialize() -> void:
	var install := OS.get_environment("NWNANALOG_CATALOG_TEST_INSTALL")
	if _check(DisplayServer.get_name() == "headless" and not install.is_empty(), "headless installed catalog required") \
			and _check(OS.get_environment("NWNANALOG_ALLOY_OFFSCREEN_CHECK") == "1", "offscreen check required"):
		_run_exploration(install)
	_visibility.close()
	native_clock_runtime.post_receive()
	native_clock_runtime.close()
	gameplay_ui.free()
	if not _failed and _check(_finished, "exploration sequence did not finish"):
		print("Alloy exploration inputs verified")
	quit(1 if _failed else 0)
