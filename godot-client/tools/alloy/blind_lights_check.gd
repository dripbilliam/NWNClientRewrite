extends "res://tools/alloy/pose_pixels_check.gd"

# Reuse the installed character stream and offscreen area setup only. No
# pixel readback or pose probe participates in this check.
const Effects := preload("res://systems/native_render/effect_world.gd")
const BLACKOUT := 5
const LIGHT := "fx_light_clr"
var _fx: Effects
var _serial := 0
var _sequence_complete := false

func _loop(id: int, action: String, stale: bool = false, paired: bool = false, visual: int = BLACKOUT) -> void:
	var source: Dictionary = _world.desired[id].object
	_serial += 1
	var changes := [{"action":action, "visualId":visual}]
	if action == "A" and visual in [243, 247]:
		var channels := []
		for value in [1.125, 1.0, 1.0, 30.0, 0.0, 0.0, 0.0, 0.0, 0.2, 1.25]:
			channels.append({"value":value})
		changes[0].visualTransform = {"keys":[0], "entries":[{"key":0,"value":{"channels":channels}}]}
	if paired: changes.push_front({"action":action, "visualId":247})
	_fx.receive_raw({"serial":_serial, "events":[{"kind":"loop", "id":id,
		"lifetime":source.nativeLifetime, "bodyPartsReceipt":{
			"revision":source.get("nativeBodyPartsRevision", 0),
			"disclosure":int(source.clientKnownLifetime) - int(stale)},
		"changes":changes}]})
	_fx.advance(0.016)

func _add(id: int, paired: bool = false) -> int:
	var previous := int(_fx.next_effect)
	_loop(id, "A", false, paired)
	for entry in _fx.entries.values():
		if entry.actor != id or entry.visual != BLACKOUT or entry.id <= previous: continue
		var runtime = entry.runtime
		if not _check(is_instance_valid(runtime) and entry.binding == _world.instances[id],
				"blackout did not start on the disclosed actor " + str(id)): return 0
		var program: Dictionary = runtime.definition.programs.get("333", {})
		if not _check(runtime.effect_id > 0 and _fx.alloy_view_lights.get(runtime.effect_id) == runtime
				and runtime.state.programPhaseFa == 2 and runtime.state.programsD0[1] == 333
				and program.get("resource") == LIGHT and program.type.value == 4
				and program.integer.param6.value == 1 and runtime.state.proceduralB8 == null
				and runtime.models.is_empty() and not runtime.definition.resources.has(LIGHT),
				"installed blackout duration program " + str(id)): return 0
		return runtime.effect_id
	_check(false, "missing received blackout " + str(id))
	return 0

func _expect(selected: int, count: int) -> bool:
	var blackouts := 0
	for entry in _fx.entries.values():
		if entry.visual == BLACKOUT:
			blackouts += 1
			if not _check(_fx.alloy_view_lights.has(entry.id), "missing registered blackout"): return false
		elif not _check(entry.visual == 247 and is_instance_valid(entry.runtime)
				and entry.runtime.models.is_empty() and not entry.definition.resources.has(LIGHT),
				"Godot companion light"): return false
	if not _check(_fx.queue.is_empty() and blackouts == count
			and not _fx._resources.has(LIGHT) and "bundles" not in _fx and _fx.models.is_empty(),
			"effect membership or duplicate Godot light preparation " + str(_serial)): return false
	if not _check(_presenter._sync_props(_world) and _presenter._sync_actors(_world, 0.0),
			"blackout owners " + _presenter._fault): return false
	if not _ok(_world.placeable_lights.publish_alloy(GENERATION, _presenter._placed)): return false
	if not _check(_presenter._sync_blind_lights(_world), "blackout sync " + _presenter._fault): return false
	if not _ok(ClassDB.class_call_static(BACKEND, &"check_blind_lights", GENERATION, selected, count)): return false
	if selected != 0:
		var result: Array[Vector3] = [Vector3.INF]
		var player := int(_world.controlled_id)
		if not _ok(ClassDB.class_call_static(BACKEND, &"focus_lighting", GENERATION, player, selected, result)): return false
		if not _check(result[0].is_finite(), "missing CX focus sample"): return false
		var before := result[0]
		for invalid in [[GENERATION + 1, player, selected], [GENERATION, player, 999999],
				[GENERATION, TRANSFER_ID if player == WIZARD_ID else WIZARD_ID, selected]]:
			var error: String = ClassDB.class_call_static(BACKEND, &"focus_lighting",
					invalid[0], invalid[1], invalid[2], result)
			if not _check(not error.is_empty() and result[0] == before, "stale CX focus sample accepted"): return false
	# These installed exterior tiles have no precipitation or residual wetness.
	# This is only the dry control for the weather bracket.
	var lighting: Dictionary = JSON.parse_string(ClassDB.class_call_static(BACKEND, &"stats")).lighting
	var sky: Dictionary = lighting.skyVisibility
	if _serial <= 1: print("CX overhead inputs ", sky)
	if not _check(lighting.sun and sky.area and sky.x == 20 and sky.y == 10,
			"incorrect sky visibility identity or bounds " + str(sky)): return false
	var cover: Dictionary = lighting.rainCover
	if _serial <= 1: print("Dry CX rain cover ", cover, " sun ", lighting.sun)
	return _check(not cover.interior and not cover.wanted and not cover.fresh and cover.bakes == 0 and cover.held == 0,
			"unexpected dry cover " + str(cover))

# Use the received DensePerf header and the same area clock as the client.
# Only the two light levels vary in this fixed exterior. The offscreen
# host independently checks the scene fog and its fold during blackout.
var _room_clock: Node
var _room_fields: Dictionary
var _clock_revision := 0

func _room_light(dim: bool) -> bool:
	if _presenter.area_clock_version == 16:
		var ambient := 0.01 if dim else 0.35
		var diffuse := 0.01 if dim else 0.65
		if not _ok(ClassDB.class_call_static(BACKEND, &"area_lights", GENERATION, 0, 0, 0,
				ambient, ambient, ambient, diffuse, diffuse, diffuse, 0.65, 0.45, 1.0, 1.0, 1.0, 2.0)): return false
		return _ok(ClassDB.class_call_static(BACKEND, &"area_fog", GENERATION, 0.25, 0.375, 0.5,
				0.5, 40.0, 60.0, 0.5, 80.0))
	if _room_clock == null:
		var path := OS.get_environment("NWNANALOG_WINDOW_AREAS")
		if not _check(FileAccess.file_exists(path), "missing DensePerf lighting headers"): return false
		var data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(path))
		if not _check(data.moduleName == "DensePerf.mod" and not data.areas.is_empty()
				and data.areas[0].area.tileset == "ttr01", "wrong exterior inputs"): return false
		_room_fields = data.areas[0].area.fields.duplicate()
		_room_fields["98"] = 0x030303
		_room_fields["9c"] = 0x030303
		_room_fields.b8 = 0x595959
		_room_fields.bc = 0xa6a6a6
		_room_fields.d8 = 1
		_world.set_meta(&"alloy_area_clock", _presenter.area_clock_version)
		_room_clock = preload("res://systems/area_environment.gd").new()
		_world.add_child(_room_clock)
		_room_clock.set_process(false)
		_room_clock.configure({}, _world)
		_room_clock.camera = Camera3D.new()
		_room_clock.add_child(_room_clock.camera)
	_clock_revision += 1
	if not _check(_room_clock.receive({"revision":_clock_revision, "state":{"fields":_room_fields,
			"time":{"timeOfDay":2 if dim else 1, "transition":0}, "minutesPerHour":1, "elapsed":0}}),
			"vision room clock refused"): return false
	return _ok(_room_clock.sample_cx_lighting(_world, GENERATION, 0.05))

func _vision(focus, visual: int) -> bool:
	if not _room_light(true): return false
	# Exercise low-light vision and the installed darkness program separately.
	var actor = _world.instances[WIZARD_ID]
	var first := 0
	var second := 0
	var observed_contribution := false
	var refused_foreign := false
	var changes := ["A", "", "", "", "A", "", "D", "D", ""]
	for step in changes.size():
		var change: String = changes[step]
		if change.is_empty(): _fx.advance(0.016)
		else: _loop(WIZARD_ID, change, false, false, visual)
		if step == 0: first = _fx.next_effect
		if step == 4: second = _fx.next_effect
		if not _check(_presenter._sync_blind_lights(_world), "vision membership " + _presenter._fault): return false
		var expected := 0
		for effect: int in _fx.alloy_view_lights:
			var runtime = _fx.alloy_view_lights[effect]
			if not _check(runtime.state.field110 != 0 and runtime.models.is_empty() and
					runtime.definition.has("effect_channels") and runtime.definition.effect_channels[9].value == 1.25,
					"wrong vision effect or dropped transform"): return false
			if runtime.state.attached114:
				if not _check(expected == 0, "two competing vision lights attached"): return false
				expected = effect
				if not refused_foreign:
					var program: Dictionary = runtime.definition.alloy_view_programs[runtime.current_program()]
					var view: Dictionary = runtime.definition.hosts[str(WIZARD_ID)]
					var offset: Vector2 = runtime.type4_offset(view)
					var foreign: String = ClassDB.class_call_static(BACKEND, &"view_light", GENERATION, WIZARD_ID,
							effect + 10000, program.id, program.resource, program.string.param1.value, program.float.param2.value,
							runtime._slot_anchor(view, 0), runtime.type4_head(view), offset.x, offset.y, 1, runtime)
					if not _check("Invalid light transform for physical effect" in foreign, "Foreign effect acquired a light " + foreign): return false
					refused_foreign = true
		if step in [1, 2, 3] and not _check(first > 0 and expected == first, "first vision light not attached"): return false
		if step in [4, 5] and not _check(second > first and expected == second
				and _presenter._view_lights.has(first), "overlapping vision selection"): return false
		var before: int = focus.samples
		var requested: bool = focus.requested
		if not _ok(ClassDB.class_call_static(BACKEND, &"check_blind_lights", GENERATION, 0,
				_presenter._view_lights.size())): return false
		if not _check(not _presenter._sample_presented_focus(_world, GENERATION + 1, WIZARD_ID)
				and _presenter._sample_presented_focus(_world, GENERATION, TRANSFER_ID)
				and focus.samples == before and focus.requested == requested, "stale vision sample accepted"): return false
		if not _check(_presenter._sample_presented_focus(_world, GENERATION, WIZARD_ID)
				and focus.samples == before + int(requested) and not focus.requested, "lost vision sample"): return false
		if requested and not _check(focus.sample_valid and focus.excluded_effect == expected
				and focus.controlled.get_ref() == actor, "wrong vision exclusion"): return false
		var full: Array[Vector3] = [Vector3.INF]
		if not _ok(ClassDB.class_call_static(BACKEND, &"focus_lighting", GENERATION, WIZARD_ID, 0, full)): return false
		if step in [1, 2, 3, 4, 5]:
			if not _check(requested and full[0].is_finite(), "no active vision request"): return false
			if full[0].length() > focus.value.length() + 0.001: observed_contribution = true
	for tick in 120:
		if _fx.alloy_view_lights.is_empty(): break
		_fx.advance(0.1)
	if not _check(_fx.alloy_view_lights.is_empty() and _presenter._sync_blind_lights(_world)
			and _presenter._view_lights.is_empty() and _presenter._vision_effect == 0, "vision effects survived removal"): return false
	if not _ok(ClassDB.class_call_static(BACKEND, &"check_blind_lights", GENERATION, 0, 0)): return false
	if visual == 243 and not _check(observed_contribution, "active low-light vision made no contribution"): return false
	if not _check(refused_foreign, "Missing vision source refusal"): return false
	print("CX transformed vision ", visual, " scale and ownership verified, foreign source rejected")
	print("CX vision ", visual, " owners ", first, " and ", second, " released, light contribution ", observed_contribution)
	return _room_light(false)

func _sequence() -> void:
	if not await _adopt_wizard_pair(): return
	_fx = Effects.new()
	_world.effects = _fx
	_world.add_child(_fx)
	_fx.configure(_world)
	_fx.set_process(false)
	for attempt in 6000:
		if _fx.tables_ready(): break
		await process_frame
	if not _check(_fx.tables_ready(), "installed visualeffects, progfx and appearance tables"): return
	var loader := Effects.Definition.new()
	var input: Dictionary = _world.desired[WIZARD_ID].object
	var definition := loader.prepare(input, {"visualId":BLACKOUT, "sourceId":0x7f000000},
			_fx.tables, {WIZARD_ID:_fx.descriptor(WIZARD_ID)})
	if not _check(not definition.get("resources", {}).has(LIGHT)
			and definition.get("alloy_view_programs", {}).has(333),
			"blackout definition requested a second model"): return
	var focus := preload("res://systems/native_render/focus_lighting.gd").new()
	_world.add_child(focus)
	focus.configure(_world)
	_world.focus_lighting = focus
	if not _check(not focus.has_method("enable_history") and not focus.has_method("disable_history")
			and not focus.has_method("history_frame") and not focus.has_method("set_blind_lights")
			and not focus.has_method("only_light_owner") and not focus.has_method("set_stock_full_light_sink")
			and not focus.has_method("set_stock_legacy_water_sink") and "blind_light_owner" not in focus
			and "history" not in focus and "history_result" not in focus and "history_environment" not in focus,
			"Godot selector remained connected"): return
	if not _check(not focus.has_method("input_registry_snapshot") and "_input_registry" not in focus,
			"Godot light registry remained connected"): return
	if not _open_pose(): return
	_presenter.area_clock_version = ClassDB.class_call_static(BACKEND, &"area_clock_version")
	if not _room_light(false) or not _expect(0, 0) or not _vision(focus, 243) or not _vision(focus, 247): return
	# Sample the restored bright area before testing the separate blackout selector.
	focus.view_gate(_world.instances[WIZARD_ID])
	if not _expect(0, 0) or not _presenter._sample_presented_focus(_world, GENERATION, WIZARD_ID): return
	if not _check(focus.value.is_equal_approx(Vector3.ONE), "bright area not restored"): return
	var first := _add(WIZARD_ID)
	if first == 0 or not _expect(first, 1): return
	var stale_before := int(_fx.delivery.stale)
	_loop(WIZARD_ID, "D", true)
	if not _check(_fx.delivery.stale == stale_before + 1, "old disclosure accepted") or not _expect(first, 1): return
	var stale: String = ClassDB.class_call_static(BACKEND, &"blind_lights", GENERATION + 1, 0)
	if not _check(not stale.is_empty(), "another area cleared the selector"): return
	var invalid: String = ClassDB.class_call_static(BACKEND, &"blind_lights", GENERATION, 999999)
	if not _check(not invalid.is_empty(), "unknown blind light owner accepted"): return
	if not _ok(ClassDB.class_call_static(BACKEND, &"check_blind_lights", GENERATION, first, 1)): return
	_world.receive_delta([], [], TRANSFER_ID)
	_fx.advance(0.016)
	if not _expect(0, 1): return
	var second := _add(TRANSFER_ID)
	if second == 0 or not _check(second != first, "shared blackout identity") or not _expect(second, 2): return
	_world.receive_delta([], [], WIZARD_ID)
	_fx.advance(0.016)
	if not _expect(first, 2): return
	var transfer := _fx.controlled_loops_for_travel()
	_loop(WIZARD_ID, "D")
	if not _expect(0, 1): return

	# The area may still report OBJECT_INVALID even with an installed
	# creature. Require fresh CX ownership only after control arrives.
	_world.receive_delta([], [], 0x7f000000)
	_fx.accept_controlled_loops(transfer)
	_fx.advance(0.016)
	if not _expect(0, 1): return
	var prior := int(_fx.next_effect)
	_world.receive_delta([], [], WIZARD_ID)
	_fx.advance(0.016)
	var resumed := int(_fx.next_effect)
	if not _check(resumed == prior + 1 and resumed != first, "late control did not renew the effect owner"): return
	if not _expect(resumed, 2): return
	_loop(WIZARD_ID, "D")
	if not _expect(0, 1): return
	_world.receive_delta([], [], TRANSFER_ID)
	_fx.advance(0.016)
	if not _expect(second, 1): return
	# The server applies visual 247 and visual 5 together, and removes
	# overlapping loops in physical order. The companion has no selector.
	_world.receive_delta([], [], WIZARD_ID)
	_fx.advance(0.016)
	var third := _add(WIZARD_ID, true)
	if third == 0 or not _expect(third, 2): return
	var last := _add(WIZARD_ID, true)
	if last == 0 or not _expect(last, 3): return
	_loop(WIZARD_ID, "D", false, true)
	if not _expect(last, 2): return
	_loop(WIZARD_ID, "D", false, true)
	if not _expect(0, 1): return
	_world.receive_delta([], [], TRANSFER_ID)
	_fx.advance(0.016)
	# Withdraw both actors with the second loop still live.
	_sequence_complete = _expect(second, 1)

func _pose_removed() -> void:
	if _presenter == null: return
	if not _failed:
		_fx.advance(0.016)
		_expect(0, 0)
	if _presenter._owner_id != 0:
		_presenter.retire(_world)
		_check(_presenter._fault.is_empty(), _presenter._fault)
	else:
		_ok(ClassDB.class_call_static(BACKEND, &"retire"))
	var stats: Dictionary = JSON.parse_string(ClassDB.class_call_static(BACKEND, &"stats"))
	_check(stats.generation == -1 and stats.actors == 0 and stats.presents == 0
			and stats.textureReferences == 0 and stats.modelRetirement.remaining == 0
			and stats.modelRetirement.held.is_empty(), "blind light retirement " + str(stats))
	_ok(ClassDB.class_call_static(BACKEND, &"shutdown"))
	_presenter.free()
	if not _failed and _check(_sequence_complete, "incomplete vision or blackout sequence"):
		print("Alloy installed blackout ownership verified")
