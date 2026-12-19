extends SceneTree

# One malformed component of an otherwise present three-part weapon.
# Reach the real asset worker after the item resource selector has succeeded.
const Catalog := preload("res://systems/native_data/resource_catalog.gd")
const World := preload("res://systems/native_render/live_world_pending_appearances.gd")
const Stream := preload("res://systems/native_render/creature_stream.gd")
const SOURCE := preload("res://tools/alloy/actor_install_inputs_test.gd").SOURCE
const AREA := 37
const ID := 761
const BAD := "auditheld_m_001"
var _failed := false

func _initialize() -> void:
	call_deferred("_run")

func _check(ok: bool, reason: String) -> bool:
	if not ok:
		push_error("Held equipment failure — " + reason)
		_failed = true
	return ok

func _catalog() -> Catalog:
	var catalog := Catalog.new()
	var entries := {
		"auditactor:2002":{"identity":"wearer", "bytes":SOURCE.to_ascii_buffer()},
		"auditpaint:3":{"identity":"paint", "bytes":PackedByteArray([0,0,2, 0,0,0,0,0, 0,0,0,0, 1,0,1,0, 24,0, 30,70,140])}}
	for part in ["auditheld_b_001", BAD, "auditheld_t_001"]:
		var bytes := SOURCE.replace("auditactor", part).to_ascii_buffer()
		if part == BAD: bytes = "invalid mdl".to_ascii_buffer()
		entries[part + ":2002"] = {"identity":part, "bytes":bytes}
	for table in Stream.ACTOR_RULE_TABLES:
		var data := " Label\n0 unused\n"
		if table == "appearance": data = " RACE MODELTYPE WEAPONSCALE SIZECATEGORY\n0 auditactor F 1 3\n"
		if table == "baseitems": data = " ModelType ItemClass WeaponWield WeaponSize WeaponType\n0 2 auditheld 1 3 4\n"
		entries[table + ":2017"] = {"identity":table, "bytes":("2DA V2.0\n\n" + data).to_ascii_buffer()}
	catalog.install_development_entries(entries)
	return catalog

func _exercise(native: bool, controlled: int) -> void:
	var world := World.new()
	world.area_id = AREA
	world.generation = 1
	world.recover_invalid_visuals = true
	if native: world.set_meta(&"alloy_world_output", true)
	root.add_child(world)
	world.set_process(false)
	var gear := [{"slot":16, "id":900, "item":{"baseItem":0, "modelType":2, "parts":[1,1,1]}}]
	var row := {"id":ID, "objectType":5, "areaId":AREA, "nativeLifetime":1, "clientKnownLifetime":1,
		"appearance":{"appearance":0, "equipment":gear.duplicate(true)},
		"replicated":{"position":[3,4,0], "orientation":[0,1,0], "animation":0}}
	world.receive_delta([row], [], controlled)
	var key: String = world.desired[ID].key
	var stream := Stream.new()
	stream.recover_invalid_visuals = world.recover_invalid_visuals
	stream.publication_keys = {ID:key}
	stream.admission_parent = world
	stream.entry_publication_allowed = world.can_publish_entry_object
	world.add_child(stream)
	stream.configure(_catalog(), world.pool, [row], AREA, "", controlled)
	world.batches.append({"owner":stream, "actors":true, "keys":stream.publication_keys})
	var deadline := Time.get_ticks_msec() + 15000
	while not stream.done and Time.get_ticks_msec() < deadline:
		await process_frame
	if _check(stream.done and stream.stats.model_jobs == 4, "missing worker request " + str(stream.stats.errors)):
		if native:
			var failure: Dictionary = stream.stats.object_failures.get(ID, {})
			_check(failure.get("model") == BAD and not str(failure.get("reason", "")).is_empty()
				and stream.stats.errors.size() == 1, "lost malformed model diagnostic " + str(stream.stats.errors))
			_check(stream.actors.is_empty() and stream.alloy_creature_models.is_empty()
				and stream.stats.rendered_creatures == 0, "published partial Alloy wearer")
		else:
			_check(stream.stats.errors.is_empty() and stream.stats.warnings.any(func(w):
				return w.get("model") == BAD and w.get("slot") == 16 and w.get("recovered") == true),
				"ordinary Godot recovery " + str(stream.stats.errors))
		world._profile_process(0.0)
		if native:
			_check(world.failed_objects.get(ID, {}).get("key") == key and world.stats.errors.size() == int(controlled == ID)
				and world.instances.is_empty() and world.installed.is_empty() and world.alloy_creature_models.is_empty(),
				"wrong failure scope or partial world adoption")
		else:
			_check(world.instances.has(ID) and world.instances[ID].model_names == ["auditactor"]
				and world.instances[ID].equipment_models.is_empty(), "ordinary Godot recovery did not isolate the damaged slot")
		_check(world.desired[ID].object.appearance.equipment == gear and world.signature(row) == key,
			"received equipment changed")
	world.close()
	world.free()
	await process_frame

func _run() -> void:
	root.disable_3d = true
	await _exercise(true, ID)
	await _exercise(true, -1)
	await _exercise(false, ID)
	if not _failed: print("Held equipment failure scope verified")
	quit(1 if _failed else 0)
