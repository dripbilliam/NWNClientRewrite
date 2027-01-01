extends "res://tools/alloy/work_trace_host_check.gd"

# Count the actual native submissions separately from the requested changes.
# Synthetic phase IDs keep counters distinct even in a single frame.
var _phase_id := 9000
func _stage(name: String, source: int = -1) -> int:
	var life := int(_world.desired[source].object.nativeLifetime) if _world.desired.has(source) else -1
	_phase_id += 1
	return Recorder.begin("fixture.update", _phase_id, 1, source, life, name, "publication_count_check")

func _sync_shields(name: String, source: int = -1, repeats := 1) -> bool:
	var token := _stage(name, source)
	var ok := true
	for i in repeats:
		if not _ok(_fx.sync_effect_models(GENERATION, _presenter)):
			ok = false
			break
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
	if not _sync_shields("shields-idle", -1, 32): return false
	if not _cycle_prop(CHEST) or not _sync_shields("unrelated-chest", CHEST): return false
	if not _cycle_actor(WIZARD_ID) or not _sync_shields("first-wizard", WIZARD_ID): return false
	if not _cycle_actor(TRANSFER_ID) or not _cycle_prop(CHEST) or not _sync_shields("second-and-chest"): return false
	if not _cycle_actor(WIZARD_ID) or not _cycle_actor(TRANSFER_ID) or not _sync_shields("both-wizards"): return false
	shields[0].scale = Vector3.ONE * 1.1
	if not _cycle_prop(CHEST) or not _sync_shields("one-scale", CHEST): return false
	var at: Vector3 = shields[1].position
	shields[1].position = at + Vector3(0.125, 0, 0)
	if not _sync_shields("shields-shift"): return false
	shields[1].position = at
	if not _sync_shields("shields-back"): return false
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

func _roster() -> bool:
	# Creature 757 at x=15 sees 752 at 12 and 753 at 17. Actor 751
	# is outside five metres. They share one collected roster each tick.
	const Targets := preload("res://systems/native_render/creature_look_targets.gd")
	const SHOW := [true, false]
	const HIDE := [false, false]
	var targets := Targets.new()
	targets.set_roster([{"objectId":SATYR, "isDM":false}, {"objectId":FIXED_ROBE, "isDM":false}])
	var observer: Dictionary = _world.desired[TRANSFER_ID].object
	var before: Variant = observer.get("playerState")
	var present := observer.has("playerState")
	var valid := true
	for trial in [
			["numeric", {SATYR:SHOW, FIXED_ROBE:SHOW}, FIXED_ROBE],
			["string", {str(SATYR):SHOW, str(FIXED_ROBE):SHOW}, FIXED_ROBE],
			["shadow", {SATYR:SHOW, FIXED_ROBE:null, str(FIXED_ROBE):SHOW}, SATYR],
			["unmatched", {SATYR:SHOW}, FIXED_ROBE],
			["none", {}, Targets.END]]:
		var token := _stage("look-" + trial[0])
		observer.playerState = {"visibility":trial[1]}
		for i in 16:
			targets.begin_frame()
			for id in [TRANSFER_ID, WIZARD_ID]:
				var selected := targets.select(_world, id, {}, _world.motion.objects[id])
				var expected: int = trial[2] if id == TRANSFER_ID else Targets.END
				if selected != expected: valid = false
				Recorder.event("fixture.look", id, -1, -1, -1, str(selected), "publication_count_check", "selected")
		Recorder.end(token, "checked" if valid else "failed")
		if not valid: break
	if present: observer.playerState = before
	else: observer.erase("playerState")
	return _check(valid, "Roster target or visibility priority changed")

func _motion_ticks(name: String, seconds: float, ticks := 1) -> bool:
	var token := _stage(name)
	if name in ["walk-one", "walk-join", "walk-two"]:
		Recorder.event("fixture.motion_batch", -1, -1, -1, -1, "kernel" if _world.motion.use_native_batch else "script",
				"publication_count_check", "active")
	for i in ticks:
		_world._profile_process(seconds)
		if not _presenter._sync_actors(_world, seconds):
			Recorder.end(token, "failed")
			return _check(false, name + " " + _presenter._fault)
	Recorder.end(token, "checked")
	return not _failed

func _motion_updates() -> bool:
	if not _check(_presenter._actors.size() == 4 and _presenter._actors.has_all(
			[WIZARD_ID, TRANSFER_ID, SATYR, FIXED_ROBE]), "Motion fixture requires --skins"): return false
	if not _motion_ticks("motion-prime", 0.016) or not _motion_ticks("motion-steady", 0.016, 8): return false
	# NetworkMotion carries fractional milliseconds. Exercise this before
	# the turn and correction with all four actors stationary.
	if not _motion_ticks("motion-fractional", 1.0 / 60.0, 30): return false
	if not _motion_ticks("motion-resume", 0.016): return false
	_movement(1, WIZARD_ID, {"orientation":[1,0,0]})
	if not _motion_ticks("motion-turn", 0.016, 4): return false
	var wizard: Dictionary = _world.motion.objects[WIZARD_ID]
	if not _check(wizard.orientation.x > 0 and wizard.orientation.y > 0, "Expected an intermediate turn"): return false
	_movement(2, WIZARD_ID, {"position":[6,5,0], "animation":0, "path":[]})
	if not _motion_ticks("motion-correct", 0.016, 4): return false
	if not _check(wizard.correction == 448 and wizard.render.x > 5 and wizard.render.x < 6, "Missing position correction"): return false
	if not _motion_ticks("motion-quantum", 0.012) or not _motion_ticks("motion-quantum-repeat", 0.012): return false
	var token := _stage("motion-readmit", TRANSFER_ID)
	var ok := _cycle_actor(TRANSFER_ID)
	Recorder.end(token, "checked" if ok else "failed")
	return ok

func _bow_step(name: String, row: Dictionary, repeats := 1) -> void:
	var original: Dictionary = _world.desired[WIZARD_ID]
	var token := _stage(name, WIZARD_ID)
	_world.desired[WIZARD_ID] = row
	for i in repeats:
		_fx.projectiles.advance(0.016)
		Recorder.event("fixture.bow.tick", WIZARD_ID, -1, -1, -1, name, "publication_count_check", "checked")
	_world.desired[WIZARD_ID] = original
	Recorder.end(token, "checked")

func _bow() -> bool:
	var shots = _fx.projectiles
	shots.set_process(false)
	for i in 6000:
		if shots.ranged_tables.has_all(["baseitems", "ammunitiontypes"]): break
		await process_frame
	if not _check(shots.ranged_tables.size() == 2 and _world.controlled_id == WIZARD_ID
			and _fx._model_generation < 0, "Expected an unbound projectile owner"): return false
	var original: Dictionary = _world.desired[WIZARD_ID]
	var bow := original.duplicate(true)
	bow.key = "fixture-bow"
	bow.object.appearance.equipment[1].item = {"baseItem":8, "modelType":2, "parts":[11,11,11]}
	_bow_step("bow-early", bow)
	var names: Array = shots.preload_models.keys()
	if not _check(not names.is_empty(), "Missing installed bow models"): return false
	for model in names:
		if not _check(not _fx._resources.has(model) and _catalog.has_resource(model, 2002)
				and not _catalog.has_resource(model, 2078), "Expected a fresh projectile MDL " + model): return false
	if not _ok(_fx.sync_effect_models(GENERATION, _presenter)): return false
	_bow_step("bow-first", bow)
	if not _check(_fx._resources.has_all(names), "Pending hints were not retried"): return false
	_bow_step("bow-steady", bow, 32)
	_bow_step("bow-away", original)
	if not _check(shots.preload_models.is_empty(), "Sword kept bow models"): return false
	_bow_step("bow-return", bow)
	if not _check(shots.preload_models.keys() == names, "Changed projectile hints"): return false
	# Replacing a ranged table must revisit the hints even for the same gear.
	shots.accept_table("ammunitiontypes", shots.ranged_tables.ammunitiontypes.duplicate(true))
	_bow_step("bow-reload", bow)
	if not _check(shots.preload_models.keys() == names, "Reloaded projectile hints"): return false
	_bow_step("bow-end", original)
	return true

# The second wizard has a different outfit on the same body model. Sample
# the equipment handoff on a live walking owner after each scene step.
func _walk_handoff() -> bool:
	var actor = _world.instances[TRANSFER_ID]
	var accepted := []
	_world.observe_movement([{"id":TRANSFER_ID, "clientKnownLifetime":TRANSFER_ID, "revision":1, "created":false,
		"rawMotionMirror":true, "changes":{"position":[15,5,0], "animation":2, "orientation":[0,1,0], "path":[[15,5,0],[15,9,0]]},
		"initial":{"position":[15,5,0], "animation":2, "walkRate":2000, "runRate":4000}}], accepted)
	if not _check(accepted.size() == 1, "Walking handoff movement"): return false
	var last := 0.0
	for tick in 4:
		_world._profile_process(0.016)
		if not _check(_presenter._sync_actors(_world, 0.016), _presenter._fault): return false
		var token := _stage("swap-" + str(tick), TRANSFER_ID)
		var sample: Dictionary = _world._equipment_gait(TRANSFER_ID, actor, _world.instances[WIZARD_ID],
				{"equipment_from":actor.get_instance_id()})
		Recorder.end(token, "checked")
		if not _check(not sample.is_empty() and sample.clip == "walk" and sample.time > last and sample.time < sample.length,
				"Stale walking handoff " + str([tick, sample.get("clip"), sample.get("time"), sample.get("length")])): return false
		last = sample.time
	# Follow one already-walking wizard, then move a second wizard on the
	# neighbouring tile. Leave both other actors stationary as controls.
	if not _motion_ticks("walk-one", 0.016, 16): return false
	_movement(3, WIZARD_ID, {"position":[6,5,0], "animation":2, "orientation":[0,1,0],
			"path":[[6,5,0],[6,9,0]], "walkRate":2000, "runRate":4000})
	if not _motion_ticks("walk-join", 0.016): return false
	if not _motion_ticks("walk-two", 0.016, 16): return false
	for id in [WIZARD_ID, TRANSFER_ID]:
		var movement: Dictionary = _world.motion.objects[id]
		if not _check(movement.active and movement.render.y > 5 and movement.render.y < 9
				and _world.instances[id].rigs.playback_state(id, 0).clip == "walk", "Lost walking owner " + str(id)): return false
	# A different model side invalidates the primary read, even if both
	# sides currently resolve the same clip. Use the normal playback setter.
	var rigs = actor.rigs
	var side := int(_world.combat.engine.states[TRANSFER_ID].context.get("fieldE0", 0))
	rigs.set_playback(TRANSFER_ID, 2, 1.0, true, false, side + 1)
	if not _check(rigs.entities[TRANSFER_ID].side != side and rigs.alloy_error.is_empty(), "Set alternate side"): return false
	var mismatch := _stage("walk-side", TRANSFER_ID)
	_world.apply_pose(TRANSFER_ID)
	var current: bool = rigs.alloy_error.is_empty() and rigs.entities[TRANSFER_ID].side == side
	Recorder.end(mismatch, "checked" if current else "failed")
	return _check(current, "Walking side was not restored")

func _delta_lamps() -> bool:
	var lights = _world.placeable_lights
	var rows := []
	for i in 48:
		rows.append({"id":10000 + i, "appearance":267, "position":[1 + 2 * (i % 8), 1 + i / 8, 0]})
	for stage in ["prime", "repeat", "replace", "mutate", "restore"]:
		var token := _stage("delta-lamps-" + stage)
		var source := rows
		if stage == "replace": source = rows.duplicate(true)
		if stage == "mutate": rows[0].position[0] = 42
		for i in (32 if stage == "repeat" else 1):
			Recorder.event("fixture.header", -1, -1, -1, -1, "", "publication_count_check", "sent")
			lights.receive_area(source, stage != "mutate")
		var ok: bool = lights.area_records.size() == 48 and lights.area_records[10000].position == source[0].position
		Recorder.end(token, "checked" if ok else "failed")
		if not _check(ok, "Area light map " + stage): return false
		if stage == "replace": rows = source
		if stage == "mutate": rows[0].position[0] = 1
	lights.receive_area([])
	return true

func _delta_updates() -> bool:
	if not _delta_lamps(): return false
	# Name changes must reach consumers even with identical model inputs.
	var ids := [WIZARD_ID, SATYR, FIXED_ROBE, TRANSFER_ID]
	var installed: Dictionary = _world.instances.duplicate()
	_world.invalidate_planning()
	for stage in ["prime", "stable", "quiet"]:
		if stage == "quiet": _world._remember_quiet()
		var token := _stage("delta-" + stage)
		var ok := true
		for i in (16 if stage == "stable" else 1):
			var rows := []
			for id in ids:
				var row: Dictionary = _world.desired[id].object.duplicate(true)
				row.appearance.name = "%s-%d-%d" % [stage, i, id]
				rows.append(row)
			_world.receive_delta(rows, [], WIZARD_ID)
			for row in rows:
				var id: int = row.id
				ok = ok and _world.instances.get(id) == installed[id] and _world.desired[id].key == _world.installed[id] \
						and _world.desired[id].object.appearance.name == row.appearance.name
		Recorder.end(token, "checked" if ok else "failed")
		if not _check(ok, "Delta delivery " + stage): return false
		if stage == "quiet" and not _check(_world._planning_quiet, "Unchanged keys lost quiet planning"): return false
	_world.invalidate_planning()

	# Use an uninstalled row to change the equipment and lifetimes without
	# replacing the four installed owners needed for the native checks.
	var extra: Dictionary = _world.desired[WIZARD_ID].object.duplicate(true)
	extra.id = 758
	extra.nativeLifetime = 758
	extra.clientKnownLifetime = 758
	var token := _stage("delta-invalidate")
	var ok := true
	for step in 6:
		match step:
			1: extra.appearance.name = "renamed"
			2: extra.appearance.equipment = [{"slot":16, "item":{"baseItem":1, "parts":[1,2,3]}}]
			3: extra.appearance.equipment[0].item.parts[0] = 4
			4:
				extra = extra.duplicate(true)
				extra.clientKnownLifetime += 1
			5: _world.receive_delta([], [758], WIZARD_ID)
		_world.receive_delta([extra], [], WIZARD_ID)
		ok = ok and _world.desired[758].key == _world.signature(extra)
	_world.receive_delta([], [758], WIZARD_ID)
	ok = ok and not _world.desired.has(758)
	Recorder.end(token, "checked" if ok else "failed")
	return _check(ok, "Changed model input, lifetime or removal retained an old key")

func _callback_controls() -> bool:
	# Both wizards are still walking. Deliver a genuine repeat request with
	# a listener attached to one wizard, then remove it and request again.
	var rigs = _world.instances[WIZARD_ID].rigs
	var events := []
	var listener := func(id: int, index: int, event: String, serial: int):
		events.append([id, index, event, serial])
	for connected in [true, false]:
		if connected: rigs.model_event.connect(listener)
		var token := _stage("callback-listener" if connected else "callback-detached")
		for id in [WIZARD_ID, TRANSFER_ID]: _world.apply_pose(id)
		var ok := events.size() == (2 if connected else 0)
		if ok and connected:
			for i in 2:
				var slot := 11 if i == 0 else 0
				var serial := int(rigs.entities[WIZARD_ID].models[slot].get("play_serial", 0))
				ok = ok and events[i] == [WIZARD_ID, slot, "startwalk", serial]
		Recorder.end(token, "checked" if ok else "failed")
		if connected: rigs.model_event.disconnect(listener)
		if not _check(ok, "Raw callback order and serial " + str(events)): return false
		events.clear()
	return true

func _wind_controls() -> bool:
	const Wind := preload("res://systems/native_data/creature_wind.gd")
	var ids := [WIZARD_ID, SATYR, FIXED_ROBE, TRANSFER_ID]
	var facts := {"paused":false}
	var phase := func(id: int, _instance: Node3D) -> int: return int(id == WIZARD_ID or id == TRANSFER_ID)
	var mode := func() -> int:
		Recorder.event("fixture.wind_mode", -1, -1, -1, -1, "", "publication_count_check", "called")
		return 2 if facts.paused else 0
	_world.configure_creature_wind(Wind.PLAYER, phase, mode)
	var player = _world.instances[WIZARD_ID]
	var unloaded: StringName = _world.GoreModel.UNLOADED
	if not _check(not player.has_meta(unloaded), "Wind fixture starts loaded"): return false
	for step in [
			["player", Wind.PLAYER, WIZARD_ID, [WIZARD_ID], 16],
			["handoff", Wind.PLAYER, TRANSFER_ID, [TRANSFER_ID], 1],
			["paused", Wind.PLAYER, TRANSFER_ID, [], 1],
			["visible", Wind.VISIBLE_CREATURES, WIZARD_ID, [WIZARD_ID, TRANSFER_ID], 1],
			["steady", Wind.VISIBLE_CREATURES, WIZARD_ID, [WIZARD_ID, TRANSFER_ID], 4],
			["unloaded", Wind.VISIBLE_CREATURES, WIZARD_ID, [TRANSFER_ID], 1],
			["off", Wind.OFF, WIZARD_ID, [], 1]]:
		_world.set_creature_wind_mode(step[1])
		_world.controlled_id = step[2]
		facts.paused = step[0] == "paused"
		if step[0] == "unloaded": player.set_meta(unloaded, true)
		var token := _stage("wind-" + step[0])
		var ok := true
		for i in step[4]:
			for id in ids:
				if not _presenter._sync_actor_wind(_world, id, _world.instances[id]): ok = false
				if _presenter._actors[id].get("wind", false) != (id in step[3]): ok = false
		Recorder.end(token, "checked" if ok else "failed")
		if step[0] == "unloaded": player.remove_meta(unloaded)
		if not _check(ok, "Wind " + step[0] + " " + _presenter._fault): return false
	return true

func _floor_controls() -> bool:
	const FloorProbe := preload("res://tools/alloy/motion_floor_check.gd")
	var owner := FloorProbe.World.new()
	root.add_child(owner)
	var layout := FloorProbe.Bsp.new()
	var mesh := ArrayMesh.new()
	var ok: bool = owner.scene.configure(owner, owner.guard, owner.witness, true) \
			and layout.build(1,1,5,10.0).available and owner.scene.begin_stock_scene(layout)
	var tile := FloorProbe.make_floor(owner, mesh)
	ok = ok and owner.scene.admit_stock_placement(tile)
	var original: Callable = _world.motion.support_query
	_world.motion.support_query = owner.scene.query
	var surface := FloorProbe.CountingSurface.new()
	owner.surface = surface
	owner.reset_counts()
	var token := _stage("floor-shared")
	for i in 16:
		for id in [WIZARD_ID, TRANSFER_ID]:
			var child := Recorder.begin("fixture.projection", id, id, -1, -1, "", "publication_count_check")
			var state := {"position":Vector3(3,4,1 if id == WIZARD_ID else 7)}
			var point: Vector3 = _world.motion._resolve_path_support(state, Vector3(3,4,0))
			ok = ok and is_equal_approx(point.z, 1.0)
			Recorder.end(child, "projected")
	ok = ok and owner.reads == 160 and owner.scope_count == 192
	Recorder.end(token, "checked" if ok else "failed")
	_world.motion.support_query = original
	owner.scene.retire()
	owner.free()
	return _check(ok, "First and second ray with shared floor")

func _program_ticks(name: String, period := -1) -> bool:
	const Fixture = preload("res://tools/alloy/bound_alpha_check.gd")
	var colors := []
	var publish := func(id, pivot, rgb, world):
		if id != 1 or pivot != world.instances[1] or not rgb is Vector3: return false
		colors.append(rgb)
		return true
	var fx
	if period < 0:
		fx = Fixture.duration_fixture(root, true, publish)
		for i in 4: fx.advance(0.016)
		colors.clear()
	else:
		fx = Fixture.alpha_fixture(root, period, publish)
	var owner: Node = fx.world
	var body = owner.instances[1]
	var entry = fx.entries[3].runtime
	var before: int = body.publications if period >= 0 else 0
	var frames := []
	for id in 4: frames.append(fx.entries[id + 1].runtime.clock.frames)
	var token := _stage(name)
	var ok := true
	for tick in 32:
		body.position = Vector3(tick, 1, 2)
		fx.advance(0.016)
		if period >= 0:
			var word := Fixture.Alpha.word(entry.state.field100)
			for index in 17:
				if body.actor_alpha.models[index].alpha_word != word: ok = false
		elif colors.size() != tick + 1:
			ok = false
		for id in 4:
			var runtime = fx.entries[id + 1].runtime
			if runtime.clock.frames != frames[id] + tick + 1: ok = false
			if fx.world_audio.voices[runtime.state.sound118].position != [float(tick), -2.0, 1.0]: ok = false
	if period >= 0: ok = ok and body.publications == before + 32 and colors.is_empty()
	else: ok = ok and colors.size() == 32 and colors.front() != colors.back()
	Recorder.end(token, "checked" if ok else "failed")
	fx.close()
	owner.free()
	return _check(ok, name + " model words, publications, clocks or sound")

func _retained_scenery() -> bool:
	# Match the two installed tiles in pose_pixels_check for any footfall
	# delivered during the longer motion sequence.
	var tiles := []
	for index in 2:
		tiles.append({"model":"ttr01_p03_01", "orientation":0, "position":Vector3(5+10*index,0,-5)})
	_world._terrain_definition_ready({"width":2, "height":1, "models":{"ttr01_p03_01":[0,1]}, "tiles":tiles})
	for i in 6000:
		if _world.surface.done and not _fx.footstep_tables_pending(): break
		await process_frame
	if not _check(_world.surface.ready() and not _fx.footstep_tables_pending(), "Motion surfaces"): return false
	if not await _bow(): return false
	if not _shields() or not _beam() or not _lamps() or not _motion_updates(): return false
	if not _roster() or not _walk_handoff(): return false
	if not _delta_updates() or not _callback_controls() or not _wind_controls(): return false
	if not _floor_controls(): return false
	if not _program_ticks("alpha-steady", 0) or not _program_ticks("alpha-pulse", 111): return false
	if not _program_ticks("color-cycle"): return false
	print("Publication counts verified")
	return true
