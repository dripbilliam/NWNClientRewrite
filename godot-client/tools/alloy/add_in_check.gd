extends "res://tools/alloy/pose_pixels_check.gd"

# Reuse installed actor admission and the offscreen owner, without drawing.
# The optional animation source is requested by name on one live Gob.
func _inspect(source: String, clip: String, playing: int, index := 0) -> bool:
	return _ok(ClassDB.class_call_static(BACKEND, &"check_add_in", GENERATION, WIZARD_ID,
		index, source, clip, playing))

func _load_source(source: String, index := 0) -> bool:
	return _ok(_actor.rigs.load_add_in_animations(WIZARD_ID, index, source))

func _query(name: String, expected: float, index := 0, active := false) -> bool:
	var rigs = _actor.rigs
	var result: Vector2 = rigs._alloy_animation(index, name)
	if not _ok(rigs.alloy_error): return false
	# Both reads must report the same two native floats before the next scene step.
	var reference: Array[float] = [NAN, NAN]
	if not _ok(ClassDB.class_call_static(BACKEND, &"get_animation", GENERATION, WIZARD_ID, index, name, reference)): return false
	if not _check(PackedFloat32Array([result.x, result.y]).to_byte_array() == PackedFloat32Array(reference).to_byte_array(),
			"CX clock mismatch %d %s %s" % [index, name, [result, reference]]): return false
	if not _check(is_equal_approx(result[1], expected) and (result[0] >= 0.0 if active else result[0] == -1.0),
			"query %d %s %s" % [index, name, result]): return false
	if index == 0 and name.to_lower() == "pausetrd":
		const TRADE := 57
		var entry: Dictionary = rigs.entities[WIZARD_ID]
		if not _check(rigs.clip_name(WIZARD_ID, TRADE) == "pausetrd", "trade action mapping"): return false
		var primary: float = rigs.primary_clip_length(WIZARD_ID, TRADE)
		var length: float = rigs.clip_length(WIZARD_ID, TRADE, entry.side)
		var phase: float = rigs.retained_animation_time(WIZARD_ID, TRADE)
		if not _check(is_equal_approx(primary, expected) and length == primary and is_equal_approx(phase, maxf(result[0], 0.0)),
				"public clip query %s %s" % [name, [primary,length,phase,result]]): return false
		print("Installed action ", TRADE, " CX time/length ", result)
	return true

func _reject_query(generation: int, index: int) -> bool:
	var output: Array[float] = [72.0, 73.0]
	var error: String = ClassDB.class_call_static(BACKEND, &"get_animation", generation, WIZARD_ID, index, "walk", output)
	if not _check(not error.is_empty() and output == [72.0,73.0], "invalid query published a result"): return false
	var result: Variant = ClassDB.class_call_static(BACKEND, &"animation_times", generation, WIZARD_ID, index, "walk")
	return _check(result is String and result.get_slice("\n", 0) == error.get_slice("\n", 0), "invalid CX clock diagnostic")

func _sequence() -> void:
	if not _open_pose(): return
	if not _check(_presenter._sync_actors(_world, 0.0) and _presenter.owns_actor(WIZARD_ID, _actor),
			"installed add-in actor " + _presenter._fault): return
	var rigs = _actor.rigs
	var model: Dictionary = rigs.entities[WIZARD_ID].models[0]
	if not _inspect("a_ba", "pausetrd", 0) or not _inspect("", "plparrys", -1): return
	if not _query("pausetrd",2.83333) or not _query("plparrys",-1.0): return
	if not _query("", -1.0): return
	if not _reject_query(GENERATION-1,0) or not _reject_query(GENERATION,-1): return
	var frozen := [0.0, 0.0]
	frozen.make_read_only()
	for invalid in [frozen, [0.0], [0,0.0]]:
		var refusal: String = ClassDB.class_call_static(BACKEND, &"get_animation", GENERATION, WIZARD_ID, 0, "walk", invalid)
		if not _check(not refusal.is_empty(), "invalid query buffer"): return
	if not _load_source("a_gnome") or not _inspect("a_gnome", "pausetrd", 0): return
	if not _query("PaUsEtRd",4.0) or not _query("plparrys",1.0): return
	if not _inspect("a_gnome", "plparrys", 0): return
	# No source inference from flags, replacements or a gameplay clip library.
	if not _check(not model.names.has("plparrys"), "Godot received the add-in library"): return
	var rejected := [
		rigs.load_add_in_animations(WIZARD_ID, 0, "absent_zz_anim"),
		rigs.load_add_in_animations(WIZARD_ID, 0, ""),
		rigs.load_add_in_animations(WIZARD_ID, 0, "a_dwarf.wok"),
		rigs.load_add_in_animations(WIZARD_ID, -1, "a_dwarf"),
		rigs.load_add_in_animations(WIZARD_ID + 1, 0, "a_dwarf"),
		ClassDB.class_call_static(BACKEND, &"load_add_in_animations", GENERATION - 1, WIZARD_ID, 0, "a_dwarf")]
	for error: String in rejected:
		if not _check(not error.is_empty(), "invalid add-in request succeeded"): return
	if not _inspect("a_gnome", "plparrys", 0): return
	if not _load_source("a_dwarf") or not _inspect("a_gnome", "", 2): return
	if not _inspect("a_dwarf", "plparrys", 0) or not _inspect("a_dwarf", "standup", 0): return
	if not _query("pausetrd",0.5): return
	if not _load_source("a_gnome") or not _load_source("a_gnome"): return
	if not _inspect("a_dwarf", "", 2) or not _inspect("", "standup", -1): return
	if not _load_source("a_dwarf", 1) or not _inspect("a_dwarf", "standup", 0, 1): return
	if not _inspect("", "standup", -1) or not _query("standup",1.0,1) or not _query("standup",-1.0): return
	# Use the production combat replacement and Parts dispatch. The installed
	# base model has no local player entry for this clip.
	var combat = _world.combat
	combat.sync_animation_replacements(WIZARD_ID, {"animationReplacements":[{"old":"pausetrd","replacement":"plparrys"}]})
	if not _check(rigs.clip_name(WIZARD_ID,57) == "plparrys", "combat replacement"): return
	rigs.set_playback(WIZARD_ID, 57, 1.0, true)
	combat.sync_animation_replacements(WIZARD_ID, {"animationReplacements":[]})
	if not _ok(rigs.alloy_error) or not _inspect("a_gnome", "plparrys", 1): return
	if not _ok(ClassDB.class_call_static(BACKEND, &"advance_world_scene", GENERATION, 0.016, WIZARD_ID, 2, 0.0, 0.0, 0.0)): return
	if not _inspect("a_gnome", "plparrys", 1): return
	if not _query("plparrys",1.0,0,true) or not _check(rigs._alloy_animation(0,"plparrys")[0] > 0.0, "stationary native playhead"): return
	var inspected := preload("res://systems/native_entity_snapshot.gd").capture(_world, WIZARD_ID, "", _presenter)
	if not _check(inspected.get("cx_playback", {}).get("available", false), "missing Inspector actor"): return
	var found := false
	for run: Dictionary in inspected.cx_playback.pieces[0].runs:
		if run.clip == "plparrys" and run.time == rigs._alloy_animation(0,"plparrys")[0]: found = true
	if not _check(found and not inspected.models[0].instantiated_clips.has("plparrys"),
			"Inspector lost the playing CX add-in outside the rig library"): return
	# A normal gameplay request for a shared name must select the installed
	# add-in's actual AnimDef even though the gameplay rig has a base clip.
	if not _check(rigs.alloy_actor_bound(WIZARD_ID) and model.get("alloy_piece") == 0
			and model.get("play_animation") is Callable and model.play_animation.is_valid(),
			"missing CX body playback binding"): return
	rigs.set_playback(WIZARD_ID, 57, 1.0, true)
	if not _check(rigs.request_moving_melee(WIZARD_ID, "2hparrys"), "overlay dispatch refused"): return
	if not _inspect("a_gnome", "2hparrys", 1) or not _inspect("a_gnome", "pausetrd", 1): return
	if not _check(model.play_animation.call("2hparrys", 1.0, 128, 0.0), "end overlay"): return
	if not _check(not model.play_animation.call("2hparrys", 1.0, 128, 0.0), "repeated end succeeded"): return
	if not _check(not model.play_animation.call("missing_cx", 1.0, 0, 0.0), "absent clip played"): return
	if not _ok(rigs.alloy_error) or not _inspect("a_gnome", "pausetrd", 1): return
	if not _remove_sources(rigs, model): return
	_samples += 1

func _remove_sources(rigs, model: Dictionary) -> bool:
	const PROP := 799
	if not _ok(ClassDB.class_call_static(BACKEND, &"place", GENERATION, PROP, "plc_x0_jar", 9)): return false
	var bad := [
		ClassDB.class_call_static(BACKEND, &"remove_add_in_animations", GENERATION, PROP, 0),
		ClassDB.class_call_static(BACKEND, &"remove_add_in_animations", GENERATION - 1, WIZARD_ID, 0),
		rigs.remove_add_in_animations(WIZARD_ID, -1),
		rigs.remove_add_in_animations(WIZARD_ID + 1, 0)]
	for error: String in bad:
		if not _check(not error.is_empty(), "invalid source removal succeeded"): return false
	if not _inspect("a_gnome", "2hparrys", 0): return false
	if not _ok(ClassDB.class_call_static(BACKEND, &"pose", GENERATION, PROP, 5, 5, 0, 0, 0, 0, 1, 1)): return false
	if not _ok(ClassDB.class_call_static(BACKEND, &"load_add_in_animations", GENERATION, PROP, 0, "a_gnome")): return false
	# CX drops the lookup source on this Gob only. A live run retains its
	# original clip. A new lookup cannot borrow it from the other owners.
	for attempt in 2:
		if not _ok(rigs.remove_add_in_animations(WIZARD_ID, 0)): return false
	if not _inspect("", "2hparrys", -1) or not _inspect("a_dwarf", "standup", 0, 1): return false
	var fresh: String = ClassDB.class_call_static(BACKEND, &"play_animation", GENERATION, WIZARD_ID, 0,
		"2hparrys", 1.0, 64, 0.0, 0)
	if not _check(fresh.contains("Alloy rejected '2hparrys'"), "borrowed a removed clip " + fresh): return false
	if not _ok(ClassDB.class_call_static(BACKEND, &"check_add_in", GENERATION, PROP, 0, "a_gnome", "2hparrys", 0)): return false
	if not _ok(ClassDB.class_call_static(BACKEND, &"advance_world_scene", GENERATION, 0.016, WIZARD_ID, 2, 0.0, 0.0, 0.0)): return false
	if not _inspect("a_gnome", "pausetrd", 1): return false
	if not _query("pausetrd",4.0,0,true) or not _query("2hparrys",-1.0): return false
	# Stop through the bound game's playback path. CX releases the active
	# add-in clip and the next lookup must reach the original model.
	rigs._stop_model_playback(model)
	if not _ok(rigs.alloy_error) or not _check(model.clip == "", "CX base run did not stop"): return false
	if not _query("pausetrd",2.83333): return false
	if not _ok(rigs.alloy_error) or not _inspect("a_ba", "pausetrd", 0): return false
	if not _ok(ClassDB.class_call_static(BACKEND, &"remove_add_in_animations", GENERATION, PROP, 0)): return false
	if not _inspect("a_gnome", "", 2): return false
	if not _ok(rigs.remove_add_in_animations(WIZARD_ID, 1)) or not _inspect("a_dwarf", "", 2): return false
	# Leave sources attached for normal actor and prop retirement too.
	if not _ok(ClassDB.class_call_static(BACKEND, &"load_add_in_animations", GENERATION, PROP, 0, "a_gnome")): return false
	if not _ok(ClassDB.class_call_static(BACKEND, &"remove", GENERATION, PROP)): return false
	return _inspect("a_gnome", "", 2) and _load_source("a_gnome") and _load_source("a_dwarf", 1)

func _retire_static_sources() -> bool:
	# Two sibling placements in the first cell and a separate owner in the
	# next one. A gameplay withdrawal keeps the terrain placement alive.
	const CELL := 800
	const NEIGHBOR := 802
	for id in range(CELL, NEIGHBOR + 1):
		if not _ok(ClassDB.class_call_static(BACKEND, &"place_static", GENERATION, id, "plc_g01",
				15.0 if id == NEIGHBOR else 5.0, 6.0 if id == CELL + 1 else 5.0,
				0.0, 0.0, 0.0, 0.0, 1.0)): return false
	if not _ok(ClassDB.class_call_static(BACKEND, &"load_add_in_animations", GENERATION, CELL, 0, "a_gnome")): return false
	if not _ok(ClassDB.class_call_static(BACKEND, &"load_add_in_animations", GENERATION, NEIGHBOR, 0, "a_dwarf")): return false
	if not _ok(ClassDB.class_call_static(BACKEND, &"remove", GENERATION, CELL)): return false
	if not _ok(ClassDB.class_call_static(BACKEND, &"check_add_in", GENERATION, CELL, 0, "a_gnome", "plparrys", 0)): return false
	if not _ok(ClassDB.class_call_static(BACKEND, &"check_static_cell", GENERATION)): return false
	if not _ok(ClassDB.class_call_static(BACKEND, &"place_tile", GENERATION, 0, _pose_tile(0), 0, 0,
			0.0, 0.0, 0.0, 0.0, 0.0, 0.0, "", 0, 0, 0)): return false
	var stale: String = ClassDB.class_call_static(BACKEND, &"remove_add_in_animations", GENERATION, CELL, 0)
	if not _check(not stale.is_empty(), "retired static accepted source removal"): return false
	if not _inspect("a_gnome", "", 2): return false
	# Leave the surviving source for whole-area retirement.
	return _ok(ClassDB.class_call_static(BACKEND, &"check_add_in", GENERATION, NEIGHBOR, 0, "a_dwarf", "standup", 0))

func _pose_removed() -> void:
	if _presenter == null: return
	if not _failed:
		_check(_samples == 1 and _presenter.actor_count() == 0, "missing add-in run or actor removal")
		_inspect("a_gnome", "", 2)
		_inspect("a_dwarf", "", 2)
		_reject_query(GENERATION,0)
		var stale: String = ClassDB.class_call_static(BACKEND, &"load_add_in_animations", GENERATION, WIZARD_ID, 0, "a_dwarf")
		_check(not stale.is_empty(), "add-in accepted after actor retirement")
		stale = ClassDB.class_call_static(BACKEND, &"remove_add_in_animations", GENERATION, WIZARD_ID, 0)
		_check(not stale.is_empty(), "source removal accepted after actor retirement")
		if not _failed: _check(_retire_static_sources(), "static add-in lifetime")
	_presenter.retire(_world)
	var stats: Dictionary = JSON.parse_string(ClassDB.class_call_static(BACKEND, &"stats"))
	_check(stats.get("generation") == -1 and stats.actors == 0 and stats.pieces == 0
		and stats.modelRetirement.remaining == 0 and stats.modelRetirement.held.is_empty()
		and stats.modelRetirement.scene.overReleases == 0 and stats.modelRetirement.scene.doubleRetires == 0
		and stats.presents == 0, "retained add-in owner or present " + str(stats.modelRetirement))
	_ok(ClassDB.class_call_static(BACKEND, &"shutdown"))
	_presenter.free()
	if not _failed: print("Alloy add-in loading verified with installed models, replacement, native runs, explicit removal and teardown")
