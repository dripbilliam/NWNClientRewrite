extends "res://tools/alloy/work_trace_host_check.gd"

# Count the actual native submissions separately from the requested changes.
# Synthetic phase IDs keep counters distinct even in a single frame.
var _phase_id := 9000
func _stage(name: String, source: int = -1) -> int:
	var life := int(_world.desired[source].object.nativeLifetime) if _world.desired.has(source) else -1
	_phase_id += 1
	return Recorder.begin("fixture.update", _phase_id, 1, source, life, name, "publication_count_check")

func _sync_shields(name: String, source: int = -1) -> bool:
	var token := _stage(name, source)
	var ok := _ok(_fx.sync_effect_models(GENERATION, _presenter))
	Recorder.end(token, "checked" if ok else "failed")
	if not ok: return false
	var stats: Dictionary = JSON.parse_string(ClassDB.class_call_static(BACKEND, &"stats"))
	return _check(stats.effectVisible == 8 and stats.effectModels == 8, name + " lost shields")

func _cycle_prop(id: int) -> bool:
	if not _check(_presenter._unplace(id), _presenter._fault): return false
	_presenter._prop_dirty[id] = true
	return _check(_presenter._sync_props(_world) and _presenter.owns_prop(id, _world.instances[id]), "Prop readmission " + _presenter._fault)

func _cycle_actor(id: int) -> bool:
	return _check(_presenter._remove_actor(id, true) and _presenter._sync_actors(_world, 0.0)
			and _presenter.owns_actor(id, _world.instances[id]), "Actor readmission " + _presenter._fault)

func _shields() -> bool:
	if not _ok(_fx.sync_effect_models(GENERATION, _presenter)): return false
	if not _check(_fx.ensure_models({"vdr_eleshield": true}), "shield preparation"): return false
	var shields := []
	for id in [WIZARD_ID, TRANSFER_ID]:
		var hand: Node3D = _world.instances[id].rigs.node_for(id, 0, "rhand")
		for i in 4:
			var model = _fx.create_model(0, "vdr_eleshield")
			if not _check(is_instance_valid(model) and model.attach_to(hand), "shield anchor"): return false
			shields.append(model)
	if not _sync_shields("initial") or not _sync_shields("steady"): return false
	if not _cycle_prop(CHEST) or not _sync_shields("unrelated-chest", CHEST): return false
	if not _cycle_actor(WIZARD_ID) or not _sync_shields("first-wizard", WIZARD_ID): return false
	if not _cycle_actor(TRANSFER_ID) or not _cycle_prop(CHEST) or not _sync_shields("second-and-chest"): return false
	if not _cycle_actor(WIZARD_ID) or not _cycle_actor(TRANSFER_ID) or not _sync_shields("both-wizards"): return false
	shields[0].scale = Vector3.ONE * 1.1
	if not _cycle_prop(CHEST) or not _sync_shields("one-scale", CHEST): return false
	for i in shields.size():
		var id := WIZARD_ID if i < 4 else TRANSFER_ID
		var hand: Array = ClassDB.class_call_static(BACKEND, &"actor_part_pose", GENERATION, id, 0, "rhand")
		var pose: Array = shields[i].part_pose("root", true)
		if not _check(hand.size() == 7 and pose.size() == 7 and Vector3(hand[0], hand[1], hand[2]).distance_to(
				Vector3(pose[0], pose[1], pose[2])) < 0.001, "Shield missed hand " + str(i)): return false
		_fx.release_model(shields[i])
	return _check(_fx.models.is_empty(), "Retained shield")

func _beam() -> bool:
	var table: Dictionary = _fx.tables.progfx
	var resource := ""
	for index in table.orderedRows.size():
		if Effects.Definition.query(table, index, "Type", "integer").value != 7: continue
		resource = str(Effects.Definition.query(table, index, "param1", "string").value).to_lower()
		if not resource.is_empty() and _fx.model_available(resource): break
	if not _check(not resource.is_empty(), "Installed beam missing"): return false
	print("Installed beam ", resource)
	var beam = _fx.create_model(0, resource)
	if not _check(is_instance_valid(beam) and beam.attach_to(_world.instances[WIZARD_ID].rigs.node_for(WIZARD_ID, 0, "rhand"))
			and beam.reattach_references(_world.instances[TRANSFER_ID].rigs.node_for(TRANSFER_ID, 0, "rhand")), "Beam endpoints"): return false
	for id in [-1, CHEST, TRANSFER_ID, WIZARD_ID]:
		if id == CHEST and not _cycle_prop(id): return false
		if id in [WIZARD_ID, TRANSFER_ID] and not _cycle_actor(id): return false
		var token := _stage("beam-initial" if id == -1 else "beam-" + str(id), id)
		var ok := _ok(_fx.sync_effect_models(GENERATION, _presenter))
		Recorder.end(token, "checked" if ok else "failed")
		if not ok or not _check(beam.part_pose("root", true).size() == 7, "Beam pose"): return false
	_fx.release_model(beam)
	return true

func _lamp_step(name: String, expected: int, source := -1) -> bool:
	var token := _stage(name, source)
	var ok := _ok(_world.placeable_lights.publish_alloy(GENERATION, _presenter._placed))
	Recorder.end(token, "checked" if ok else "failed")
	var stats: Dictionary = JSON.parse_string(ClassDB.class_call_static(BACKEND, &"stats"))
	return ok and _check(stats.placeableLights == expected, "Lamp count " + name + " " + str(stats.placeableLights))

func _lamps() -> bool:
	const Area := preload("res://systems/native_data/area_definition.gd")
	var lights = _world.placeable_lights
	for name in ["placeables", "lightcolor"]:
		var raw := _catalog.get_resource(name, 2017)
		var parser := Area.TwoDA.new()
		lights.tables[name] = parser.parse(Area.Binary.new(raw).text(0, raw.size()))
		if not _check(parser.failure.is_empty(), name): return false
	# 48 independent area lights share the installed jar's appearance.
	var rows := []
	for i in 48:
		rows.append({"id":10000 + i, "appearance":267, "position":[1 + 2 * (i % 8), 1 + i / 8, 0]})
	lights.receive_area(rows)
	if not _lamp_step("lamps-on", 48): return false
	var toggle := {"id":10000, "objectType":9, "areaId":_world.area_id, "lightState":rows[0], "replicated":{"lightOn":false}}
	for step in [0, 1, 2, 3]:
		toggle.replicated.lightOn = step >= 2
		lights.receive([toggle])
		if not _lamp_step(["lamp-off", "lamp-still-off", "lamp-on", "lamp-still-on"][step], 47 if step < 2 else 48, 10000): return false
	lights.receive([], [10000])
	if not _lamp_step("lamp-unmask", 48, 10000): return false
	lights.receive_area([])
	return _lamp_step("lamps-clear", 0)

func _retained_scenery() -> bool:
	if not _shields() or not _beam() or not _lamps(): return false
	print("Publication counts verified")
	return true
