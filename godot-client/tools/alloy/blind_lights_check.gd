extends "res://tools/alloy/pose_pixels_check.gd"

# Reuse the installed character stream and offscreen area setup only. No
# pixel readback or pose probe participates in this check.
const Effects := preload("res://systems/native_render/effect_world.gd")
const BLACKOUT := 5
const LIGHT := "fx_light_clr"
var _fx: Effects
var _serial := 0

func _loop(id: int, action: String, stale: bool = false, paired: bool = false) -> void:
	var source: Dictionary = _world.desired[id].object
	_serial += 1
	var changes := [{"action":action, "visualId":BLACKOUT}]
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
			and not _fx.requested.has(LIGHT) and not _fx.bundles.has(LIGHT) and _fx.models.is_empty(),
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

func _sequence() -> void:
	_world.catalog = _catalog
	var other := _creature(WIZARD_ID)
	other.id = TRANSFER_ID
	other.nativeLifetime = TRANSFER_ID
	other.clientKnownLifetime = TRANSFER_ID
	other.replicated.position = [15,5,0]
	if not await _adopt(other): return
	_world.receive_delta([], [], WIZARD_ID)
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
	if not _check(not focus.has_method("enable_history") and not focus.has_method("disable_history")
			and not focus.has_method("history_frame") and not focus.has_method("set_blind_lights")
			and not focus.has_method("only_light_owner") and not focus.has_method("set_stock_full_light_sink")
			and not focus.has_method("set_stock_legacy_water_sink") and "blind_light_owner" not in focus
			and "history" not in focus and "history_result" not in focus and "history_environment" not in focus,
			"Godot selector remained connected"): return
	if not _check(not focus.has_method("input_registry_snapshot") and "_input_registry" not in focus,
			"Godot light registry remained connected"): return
	if not _open_pose() or not _expect(0, 0): return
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
	_expect(second, 1)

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
	if not _failed: print("Alloy installed blackout ownership verified")
