extends SceneTree

# Drive the client-known registry without a renderer, UI setup or live session.
const Inspection = preload("res://systems/native_entity_inspection.gd")
const Gameplay = preload("res://systems/native_gameplay_ui.gd")
const World = preload("res://systems/native_render/live_world_pending_appearances.gd")

var _failed := false

func _initialize() -> void:
	_run.call_deferred()

func _expect(condition: bool, label: String) -> void:
	if condition: return
	_failed = true
	printerr("Inspector data: " + label)

func _row(id: int, label: String, kind := 5) -> Dictionary:
	return {"id": id, "objectType": kind, "areaId": 40, "nativeLifetime": 3, "clientKnownLifetime": 9,
		"appearance": {"name": {"text": label}}, "replicated": {"animation": 1}}

func _reject_export(model: Inspection, label: String) -> void:
	var before := model.last_export
	model.export_selected()
	_expect(not model.can_export and model.selected_id == -1 and model.last_export == before
		and not model.status.is_empty(), label)

func _select(model: Inspection) -> void:
	model.refresh("71", true)
	model.select(0)
	_expect(model.selected_id == 71 and model.can_export, "current disclosed actor unavailable")

func _exercise(model: Inspection, game: Gameplay, world: World, scope: Dictionary, prefix: String) -> void:
	var other := _row(74, "Other area")
	other.areaId = 41
	var withdrawn := _row(75, "Withdrawn")
	withdrawn.replicationRemoved = true
	var actor := _row(71, "Scout 10")
	game._snapshot_disclosures([actor, _row(72, "Scout 2"), _row(73, "Door", 10), other, withdrawn], false)
	var panel := preload("res://tools/alloy/cx_entity_inspector.gd").new()
	panel.inspection = model
	panel._action("@filter", "Scout")
	var first: Dictionary = JSON.parse_string(panel._data()).inspector
	_expect(not is_instance_of(panel, CanvasItem) and panel.get_child_count() == 0 and first.labels.size() == 2,
		"inspector created Godot controls or lost its list")
	panel._action("@creatures", false)
	panel._action("@select", {"index":0, "revision":first.revision})
	_expect(model.selected_id == -1, "select from a previous result set was accepted")
	var next: Dictionary = JSON.parse_string(panel._data()).inspector
	panel._action("@select", {"index":1, "revision":next.revision})
	var details: Dictionary = JSON.parse_string(panel._data()).inspector
	_expect(details.canExport and details.selected == 1 and details.detail.contains("Scout 10"),
		"inspector events did not select the received object")
	panel._action("@export", next.revision)
	_expect(model.last_export.is_empty(), "stale export was accepted")
	# A selected record and a crowded area can each exceed the native 128 KiB
	# string limit. Check the serialized envelope, not just the display text.
	var oversized := actor.duplicate(true)
	oversized.replicated.description = "雪🪄\n\t\"\\".repeat(20000)
	game._update_disclosures([oversized], [])
	panel._action("@refresh", null)
	var large := model.detail
	_expect(large.to_utf8_buffer().size() > 131072, "fixture did not exceed the native string limit")
	var assembled := ""
	for page in range(100):
		var wire := panel._data()
		var packet: Dictionary = JSON.parse_string(wire).inspector
		_expect(wire.to_utf8_buffer().size() <= 131072 and packet.detailPage == page, "oversized or stale detail page")
		assembled += str(packet.detail)
		if packet.detailPage + 1 == packet.detailPages: break
		panel._action("@detailNext", packet.revision)
		panel._action("@detailNext", packet.revision)
	_expect(assembled == large, "lost or duplicated content in a paged record")
	# Export recaptures current playback. Its displayed pages must belong to
	# the new record even when the old one was on its final page.
	oversized.replicated.animation = 8
	game._update_disclosures([oversized], [])
	var prior_revision: int = panel._revision
	panel._action("@export", prior_revision)
	var displayed: Dictionary = JSON.parse_string(panel._data()).inspector
	_expect(displayed.detailPage == 0 and displayed.revision > prior_revision and "".join(panel._details) == model.detail
		and JSON.parse_string(model.detail).received_source.replicated.animation == 8, "export left old detail pages or revision")
	panel._action("@detailNext", prior_revision)
	_expect(panel._detail_page == 0, "stale page input moved a new export")
	var full_path := model.last_export
	if full_path.begins_with(prefix + ".entity-71-") and FileAccess.file_exists(full_path):
		var full: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(full_path))
		_expect(full.received_source.replicated.description == oversized.replicated.description, "export lost full detail")
		_expect(DirAccess.remove_absolute(full_path) == OK, "large export cleanup")
	else: _expect(false, "large export missing")
	# Scenery replaces the detail document without retaining an unrelated
	# creature as the Export target.
	model.write_export({"kind":"native-scenery-inspection","test":true}, "scenery")
	panel._sync_export(full_path)
	var scenery: Dictionary = JSON.parse_string(panel._data()).inspector
	_expect(scenery.selected == -1 and not scenery.canExport and scenery.detail == model.detail
		and scenery.detailPages == 1 and scenery.revision > displayed.revision, "scenery retained the old selection or pages")
	if model.last_export.begins_with(prefix + ".scenery-") and FileAccess.file_exists(model.last_export):
		_expect(DirAccess.remove_absolute(model.last_export) == OK, "scenery export cleanup")
	else: _expect(false, "scenery export missing")
	var crowd := []
	for i in 2200: crowd.append(_row(500 + i, "Scout " + "山".repeat(25) + str(i)))
	game._snapshot_disclosures(crowd, false)
	panel._action("@refresh", null)
	var list: Dictionary = JSON.parse_string(panel._data()).inspector
	_expect(list.listPages > 1 and list.detail == "", "unbounded list or stale detail")
	panel._action("@listNext", list.revision)
	var second: Dictionary = JSON.parse_string(panel._data()).inspector
	panel._action("@select", {"index":0, "revision":list.revision})
	_expect(model.selected_id == -1, "stale list selection")
	panel._action("@select", {"index":0, "revision":second.revision})
	_expect(model.selected_id == model.ids[list.labels.size()] and panel._data().to_utf8_buffer().size() <= 131072,
		"wrong page selection or oversize payload")
	game._snapshot_disclosures([actor, _row(72, "Scout 2"), _row(73, "Door", 10), other, withdrawn], false)
	panel.reset()
	panel.free()
	model.refresh("", true)
	_expect(model.ids == [72, 71] and model.labels.size() == 2 and model.labels[0].contains("Scout 2"),
		"area, removal, creature filtering or natural name order")
	model.refresh("dOoR", false)
	_expect(model.ids == [73], "case-insensitive all-entity lookup")
	model.refresh("73", true)
	_expect(model.ids.is_empty() and model.labels.is_empty(), "ID bypassed creature filtering")
	_select(model)
	var value: Dictionary = model.selected_snapshot()
	_expect(value.get("admission") == "not_in_render_desired" and value.get("rendered") == false
		and value.get("received_source") == actor and not model.detail.is_empty(), "missing received data before render admission")
	var traces: Array = value.get("visibility_trace", {}).get("records", [])
	if traces.size() == 1:
		var trace: Dictionary = traces[0]
		_expect(trace.known_received.available and trace.known_received.value and not trace.known_in_current_desired
			and not trace.received.position.available and not trace.instance_present, "invented admission, position or instance")
	else:
		_expect(false, "missing cold disclosure trace")
	if value.has("received_source"):
		value.received_source.replicated.animation = 99
		_expect(game.text.objects[71].replicated.animation == 1, "inspection mutated a received record")

	var fresh := actor.duplicate(true)
	fresh.replicated.animation = 2
	game._update_disclosures([fresh], [])
	model.refresh("scout", true)
	_expect(model.selected_id == 71 and model.can_export and model.detail.contains("Scout 10"),
		"refresh lost a current selection")
	model.export_selected()
	var path := model.last_export
	if path.get_base_dir() == prefix.get_base_dir() and path.begins_with(prefix + ".entity-71-") and path.ends_with(".json") and FileAccess.file_exists(path):
		var saved: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
		_expect(saved is Dictionary and saved.get("kind") == "native-entity-inspection" and saved.get("id") == 71
			and saved.get("received_source", {}).get("replicated", {}).get("animation") == 2
			and saved.received_source.get("clientKnownLifetime") == 9 and saved.received_source.get("nativeLifetime") == 3
			and saved.get("rendered") == false, "export missed the current non-rendered record")
		_expect(DirAccess.remove_absolute(path) == OK, "test export cleanup")
	else:
		_expect(false, "missing isolated local export")

	var replacement := fresh.duplicate(true)
	replacement.clientKnownLifetime += 1
	game._update_disclosures([replacement], [])
	_reject_export(model, "reused ID crossed disclosure lifetime")
	_select(model)
	var renewed := replacement.duplicate(true)
	renewed.nativeLifetime += 1
	game._update_disclosures([renewed], [])
	model.refresh("", true)
	_expect(model.selected_id == -1 and not model.can_export, "refresh silently selected a new native lifetime")
	_select(model)
	world.desired[71] = {"object": replacement}
	_reject_export(model, "stale renderer admission mixed with a new disclosure")
	world.desired.erase(71)
	_select(model)
	game._update_disclosures([], [71])
	_reject_export(model, "removed disclosure exported")
	game._update_disclosures([renewed], [])
	model.refresh("71", true)
	game._update_disclosures([_row(71, "Scout 11")], [])
	model.select(0)
	_expect(model.selected_id == -1 and not model.can_export, "stale list row selected its replacement")
	_select(model)
	scope.connection += 1
	_reject_export(model, "selection crossed a connection")
	_select(model)
	world.generation += 1
	scope.generation = world.generation
	_reject_export(model, "selection crossed an area generation")
	_select(model)
	world.retiring = true
	_reject_export(model, "retiring world exported")
	world.retiring = false
	model.reset()
	_expect(model.ids.is_empty() and model.labels.is_empty() and model.detail.is_empty()
		and not model.can_export and model.selected_id == -1, "reset retained inspector selection or detail")
	var previous := model.last_export
	model.inspect_scenery(Vector2.ZERO)
	_expect(model.last_export == previous and model.status.contains("camera"), "scenery exported without a camera")
	scope.world = null
	model.refresh("", false)
	_expect(model.ids.is_empty() and not model.can_export and not model.status.is_empty(), "inspection without a world")

func _run() -> void:
	var folder := ProjectSettings.globalize_path("res://../.cache/alloy-host").simplify_path()
	if DisplayServer.get_name() != "headless" or DirAccess.make_dir_recursive_absolute(folder) != OK:
		printerr("Inspector data check requires headless mode and the repository cache")
		quit(1)
		return
	var prefix := folder.path_join("inspector-check-%d" % OS.get_process_id())
	var game := Gameplay.new()
	game.alloy_party = true
	var world := World.new()
	world.set_meta(&"alloy_world_output", true)
	world.area_id = 40
	world.generation = 4
	world.controlled_id = 72
	root.add_child(world)
	world.set_process(false)
	var scope := {"world": world, "generation": world.generation, "connection": 2}
	var model := Inspection.new()
	model.configure(func(): return scope.merged({"known_objects": game.text.objects}),
		func(source: Dictionary): return game.text.raw(source.appearance.name), prefix)
	_exercise(model, game, world, scope, prefix)
	world.free()
	game.close()
	game.free()
	if not _failed: print("Alloy inspector data verified")
	quit(1 if _failed else 0)
