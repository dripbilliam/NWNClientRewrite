extends SceneTree

# Compare the ordinary list walk to a retained public binding. No external
# assets are required. Both arms use the real effect clocks and sound owner.
const Effects := preload("res://systems/native_render/effect_world.gd")
const Audio := preload("res://systems/native_render/effect_audio.gd")

class World extends Node3D:
	var desired := {1: {"key":"actor", "object":{"id":1, "objectType":5, "appearance":{"appearance":0},
			"nativeLifetime":1, "clientKnownLifetime":1}}}
	var installed := {1: "actor"}
	var instances := {}
	var controlled_id := 1

class Inactive extends RefCounted:
	func advance(_delta := 0.0) -> void: pass
	func gore() -> int: return 2
	func close() -> void: pass

class ObservedPhase extends "res://systems/visual_phases.gd":
	var slots: Array[int] = []

	func _word(index: int) -> int:
		slots.append(index)
		if index == 1: state.programsD0 = [65535, 65535, 17]
		return super._word(index)

var failures := []
var comparisons := 0

func _initialize() -> void:
	_run.call_deferred()

func _check(valid: bool, reason: String) -> void:
	if not valid: failures.append(reason)

static func _place(world: World, point: Vector3) -> void:
	var actor := Node3D.new()
	world.add_child(actor)
	world.instances[1] = actor
	actor.position = point

func _setup(retain: bool):
	return duration_fixture(root, retain, _publish)

static func duration_fixture(tree_root: Node, retain: bool, publish: Callable, default_entries := true):
	var world := World.new()
	tree_root.add_child(world)
	_place(world, Vector3.ZERO)
	var fx := Effects.new()
	world.add_child(fx)
	fx.set_process(false)
	fx.client = fx
	fx.world = world
	fx.world_scope = {"ticket":1}
	fx.phase_admission_cache_enabled = retain
	fx.reuse_selection_inputs = retain
	fx.compiled_selection = retain and fx.compiled_selection_available
	fx.compiled_snapshot = false
	fx.world_audio = Audio.new()
	fx.add_child(fx.world_audio)
	fx.world_audio.configure(fx)
	for field in ["casts", "blood", "parries", "special_attacks", "equipped_attacks", "creature_voices"]:
		fx.set(field, Inactive.new())
	# Three unprogrammed durations and a synchronous colour callback between
	# the second and third. A replacement must affect the third immediately.
	fx.configure_effect_highlight_writer(publish.bind(world))
	fx.tables = {"visualeffects":{"orderedRows":[{}, {}, {"ProgFX_Duration":"0"}, {}]},
			"progfx":{"orderedRows":[{"Type":"6", "param1":"0.3", "param2":"0.5", "param3":"1",
					"param4":"1", "param5":"0.2", "param6":"0.1", "param7":"317"}]},
			"appearance":{"orderedRows":[{"SIZECATEGORY":"3", "Targetable":"1"}]}}
	if default_entries:
		for visual in 4: fx.reserve(1, 1, {"visualId":visual, "sourceId":0x7f000000}, false)
	return fx

func _publish(id: int, pivot: Node3D, _color: Variant, world: World) -> bool:
	if id != 1 or pivot != world.instances[1]: return false
	if world.has_meta(&"replace"):
		world.remove_meta(&"replace")
		_place(world, Vector3(7, 8, 9))
	if world.has_meta(&"change_future_owner"):
		var field: String = world.get_meta(&"change_future_owner")
		world.remove_meta(&"change_future_owner")
		world.desired[2].object[field] += 1
	return true

func _snapshot(fx) -> PackedByteArray:
	var rows := []
	for entry in fx.entries.values():
		var runtime = entry.runtime
		var row := [entry.id, entry.removed, entry.signature, entry.binding == fx.world.instances.get(entry.actor)]
		if runtime != null:
			var clock = runtime.clock
			row.append([runtime.state, clock.frames, clock.elapsed_ms, clock.previous_ms, clock.announced])
		rows.append(row)
	for id in fx.world_audio.voices: rows.append([id, fx.world_audio.voices[id].position])
	return var_to_bytes(rows)

func _compare(pair: Array, stage: String, delta := 0.0) -> void:
	if delta > 0.0:
		for fx in pair: fx.advance(delta)
	_check(_snapshot(pair[0]) == _snapshot(pair[1]), stage)
	comparisons += 1

func _declines(fx, reason: String) -> void:
	var count: int = fx.entries[2].runtime.clock.frames
	_check(fx._advance_bound_duration(fx.entries[2], 0.007) == Effects.DurationStep.DECLINED, reason + " lead")
	_check(fx._passive_followers(fx.entries[1], fx.entries.keys(), 1, 0.007) == 0, reason + " follower")
	_check(fx.entries[2].runtime.clock.frames == count, reason + " double step")

func _exercise(pair: Array) -> void:
	for index in 3: _compare(pair, "admission %d" % index, 0.016)
	var fx = pair[1]
	_check(fx.stats.started == 4 and fx.entries.size() == 4, "missing durations")
	if not failures.is_empty(): return
	var entry: Dictionary = fx.entries[2]
	var state: Dictionary = entry.runtime.state
	_check(state.programPhaseFa == 0 and state.attached114 and state.sound118 != null, "model-only fixture")
	for arm in pair: arm.world.instances[1].position = Vector3(3, 4, 5)
	for id in [1, 2]: pair[0].entries[id].runtime.clock.advance(0.00875)
	_check(fx._advance_bound_duration(fx.entries[1], 0.00875) == Effects.DurationStep.PASSIVE, "duration lead")
	_check(fx._passive_followers(fx.entries[1], fx.entries.keys(), 1, 0.00875) == 1, "callback boundary")
	_compare(pair, "fractional clocks and sound")
	for field in ["finishedF4", "retiringE8", "closedEc", "durationFc", "startedF0"]:
		var old: int = state[field]
		state[field] = 1 - old
		_declines(fx, field)
		state[field] = old
	for i in 3:
		state.programsD0[i] = 0
		_declines(fx, "program %d" % i)
		state.programsD0[i] = 65535
		state.modelRemaining5c[i] = 1
		_declines(fx, "timer %d" % i)
		state.modelRemaining5c[i] = 0
	# Each slot is a WORD. The public effect row can replace the array
	# between ticks or edit one program without changing the binding.
	var phase = entry.runtime.phase
	var original: Array = state.programsD0
	state.programsD0 = [-1, 0x1ffff, 65535.0]
	_check(phase.passive_duration(true) and not phase.passive_duration(), "bound low words")
	for index in 3:
		var prior: Variant = state.programsD0[index]
		state.programsD0[index] = 0x1fffe
		_declines(fx, "changed low word %d" % index)
		state.programsD0[index] = prior
	state.programsD0 = [1, -1, 2]
	_check(not phase.passive_duration(true), "changed model-only programs")
	state.programPhaseFa = 2
	_check(phase.passive_duration(), "active duration only reads the middle word")
	state.programsD0 = [1, 0x10001, 2]
	_check(not phase.passive_duration(true), "changed duration program")
	state.programPhaseFa = 0
	state.programsD0 = original
	_check(phase.passive_duration(true), "original duration restored")
	state.programsD0 = PackedInt32Array([-1, -1, -1])
	_check(phase.passive_duration(true), "packed word list")
	state.programsD0 = original
	var observed := ObservedPhase.new(state.duplicate(true), {})
	observed.passive_duration_id = 65535
	_check(not observed.passive_duration(true) and observed.slots == [1, 0, 2], "live overridden program reads")
	var sound: Variant = state.sound118
	state.sound118 = null
	_declines(fx, "silent")
	state.sound118 = sound
	var reader: Callable = entry.runtime.phase.clock_host_position
	entry.runtime.phase.clock_host_position = func(_id): return null
	_declines(fx, "custom host reader")
	entry.runtime.phase.clock_host_position = reader
	var writer: Callable = entry.runtime.phase.clock_sound_position
	var alternate := Audio.new()
	for custom in [func(_id, _point): pass, alternate.move_visual_clock, writer.bind(0)]:
		entry.runtime.phase.clock_sound_position = custom
		_declines(fx, "replaced sound writer")
	entry.runtime.phase.clock_sound_position = writer
	var primary = fx.world_audio
	fx.world_audio = alternate
	_declines(fx, "replaced audio owner")
	fx.world_audio = primary
	alternate.free()
	entry.runtime.pending_geometry = 1
	_declines(fx, "pending geometry")
	entry.runtime.pending_geometry = 0
	for arm in pair:
		arm.entries[2].runtime.state.modelStates68[0] = 1
		arm.entries[2].runtime.state.modelRemaining5c[0] = 20
	_compare(pair, "impact running", 0.010)
	_compare(pair, "impact deadline", 0.010)
	_check(state.modelStates68[0] == 2, "duration transition")
	for arm in pair: arm.world.set_meta(&"replace", true)
	_compare(pair, "replacement", 0.016)
	var last: Dictionary = fx.entries[4]
	_check(last.binding == fx.world.instances[1] and last.binding != entry.binding, "stale owner after callback")
	_check(fx.world_audio.voices[last.runtime.state.sound118].position == [7.0, -9.0, 8.0], "wrong sound target")
	_compare(pair, "rebound", 0.00725)
	for arm in pair: arm.receive({"kind":"visual-remove", "actorId":1, "visualId":1, "effectId":2})
	_compare(pair, "targeted removal", 0.016)
	_check(not fx.entries.has(2) and fx.entries.has(1), "wrong retirement")
	for arm in pair: arm.world.desired[1].object.clientKnownLifetime += 1
	_compare(pair, "changed disclosure", 0.016)
	_check(fx.entries.is_empty(), "retained stale disclosure")

func _future_owner(field: String) -> void:
	# A passive clock, a Type 6 writer, then another owner's passive clock.
	# Only the later owner's received field changes. Its pivot, dictionary
	# and admission stay in place while the writer's own binding stays valid.
	var pair := []
	for retain in [false, true]:
		var arm = duration_fixture(root, retain, _publish, false)
		pair.append(arm)
		var world: World = arm.world
		var other := Node3D.new()
		world.add_child(other)
		world.instances[2] = other
		world.installed[2] = "actor"
		world.desired[2] = world.desired[1].duplicate(true)
		world.desired[2].object.id = 2
		for visual in [0, 2]:
			arm.reserve(1, 1, {"visualId":visual, "sourceId":0x7f000000}, false)
		arm.reserve(2, 1, {"visualId":1, "sourceId":0x7f000000}, false)
	for tick in 3: _compare(pair, "future owner admission %d" % tick, 0.016)
	var fx = pair[1]
	_check(fx.stats.started == 3 and fx._records_settled(), "future owner not admitted")
	if failures.is_empty():
		var clock = fx.entries[3].runtime.clock
		var frames: int = clock.frames
		_compare(pair, "unchanged future owner " + field, 0.016)
		_check(clock.frames == frames + 1 and fx._records_settled(), "unchanged owner missed its tick")
		for arm in pair: arm.world.set_meta(&"change_future_owner", field)
		_compare(pair, "writer changed future " + field, 0.016)
		for arm in pair:
			_check(arm.world.desired[2].object[field] == 2, "writer did not change " + field)
			_check(arm.entries.keys() == [1, 2] and not arm.records.has(3), "stale future " + field)
		_check(clock.closed and clock.frames == frames + 1, "stale clock advanced after " + field)
	for arm in pair:
		var world: Node = arm.world
		arm.close()
		world.free()

func _run() -> void:
	var pair := [_setup(false), _setup(true)]
	_exercise(pair)
	for fx in pair:
		var world: Node = fx.world
		fx.close()
		world.free()
	for field in ["clientKnownLifetime", "nativeLifetime"]: _future_owner(field)
	await process_frame
	if failures.is_empty(): print("Retained duration checks passed ", comparisons)
	else: printerr(failures)
	quit(0 if failures.is_empty() else 1)
