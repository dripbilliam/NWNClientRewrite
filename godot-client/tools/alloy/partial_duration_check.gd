extends "res://tools/alloy/retained_duration_check.gd"

# A pending public sibling and a private target can share the actor number.
# Compare the real clocks, sound positions and callbacks to uncached selection.
const Dummies := preload("res://systems/native_render/client_dummies.gd")

class DummyAnchor extends Node3D:
	var serial := -1
	func node_for(_slot: int, _part: String) -> Node3D: return self

class AliasPool extends Dummies:
	var interrupt: Callable
	func has(id: int, token: int) -> bool:
		if interrupt.is_valid():
			var callback := interrupt
			interrupt = Callable()
			callback.call()
		return super.has(id, token)

func _initialize() -> void:
	_check_mixed.call_deferred()

func _mixed(retain: bool, interruptible := false):
	var fx = _setup(retain)
	fx.tables.visualeffects.orderedRows.append({"Imp_Root_M_Node":"wait_fixture"})
	# Real resource gate before the model generation arrives. Slots 1..4
	# are the base fixture, with a synchronous highlight writer in slot 3.
	fx.reserve(1, 1, {"visualId":4, "sourceId":0x7f000000}, false)
	fx.reserve(1, 1, {"visualId":0, "sourceId":0x7f000000}, false)
	var pool := AliasPool.new() if interruptible else Dummies.new()
	fx.client_dummies = pool
	fx.add_child(pool)
	pool.configure(fx)
	pool.set_process(false)
	var unused := pool.allocate()
	pool.remove(unused.id)
	var dummy := pool.allocate()
	_check(dummy.id == 1 and dummy.token != 0, "private alias")
	dummy.model = DummyAnchor.new()
	pool.add_child(dummy.model)
	dummy.model.position = Vector3(9, -8, 7)
	fx.reserve(dummy.id, 0, {"visualId":0, "sourceId":0x7f000000}, true, dummy.token)
	fx.reserve(1, 1, {"visualId":0, "sourceId":0x7f000000}, false)
	fx.configure_effect_highlight_writer(_replace_pending.bind(fx))
	return fx

func _replace_pending(id: int, pivot: Node3D, color: Variant, fx) -> bool:
	var replacing: bool = fx.world.has_meta(&"replace")
	if not _publish(id, pivot, color, fx.world): return false
	if fx.world.has_meta(&"redisclose"):
		fx.world.remove_meta(&"redisclose")
		fx.world.desired[1].object.clientKnownLifetime += 1
		fx.reserve(1, 1, {"visualId":0, "sourceId":0x7f000000}, false)
	if replacing:
		fx.receive({"kind":"visual-cancel", "effectId":5})
		fx.reserve(1, 1, {"visualId":0, "sourceId":0x7f000000}, false)
	return true

func _partial(pair: Array) -> void:
	for tick in 6: _compare(pair, "admission %d" % tick, 0.016)
	var fx = pair[1]
	_check(fx.entries.size() == 8 and fx.stats.started == 7 and fx.entries[5].runtime == null
			and fx.records[5].definition.resources.has("wait_fixture"), "one pending sibling")
	_check(fx.phase_admissions.has(1), "public admission")
	if not failures.is_empty(): return
	var admission: Dictionary = fx.phase_admissions[1]
	var members: Dictionary = admission.get("partial_members", {})
	_check(members.size() == 6 and not members.has(5) and not members.has(7), "public members only")
	for id in [1, 2, 3, 4, 6, 8]:
		_check(is_same(members.get(id), fx.entries[id]), "member identity %d" % id)
	if not failures.is_empty(): return
	# Same id, binding and runtime do not confer membership on a new entry.
	var original: Dictionary = fx.entries[2]
	fx.entries[2] = original.duplicate()
	_declines(fx, "replaced entry")
	fx.entries[2] = original
	var ids: Array = fx.entries.keys()
	for id in [1, 4, 6]:
		_check(fx._advance_bound_duration(fx.entries[id], 0.00875) == Effects.DurationStep.PASSIVE,
				"partial lead %d" % id)
		_check(fx._passive_followers(fx.entries[id], ids, id, 0.00875) == (1 if id == 1 else 0),
				"crossed callback, waiting reservation or private token after %d" % id)
	for id in [1, 2, 4, 6]: pair[0].entries[id].runtime.clock.advance(0.00875)
	_compare(pair, "partial clocks and sound")
	for arm in pair: arm.world.set_meta(&"replace", true)
	_compare(pair, "synchronous replacement", 0.016)
	_check(fx.entries[1].binding != fx.world.instances[1] and fx.entries[4].binding == fx.world.instances[1]
			and fx.entries[8].binding == fx.world.instances[1], "physical callback boundary")
	_check(not fx.entries.has(5) and fx.entries.has(9) and fx.entries[9].runtime == null
			and not is_same(fx.phase_admissions.get(1), admission), "membership change during callback")
	_compare(pair, "admit new sibling", 0.00725)
	_check(fx.entries[9].runtime != null and fx.phase_admissions[1].get("partial_members") == null,
			"complete public admission")
	for arm in pair: arm.world.desired[1].object.clientKnownLifetime += 1
	_compare(pair, "public disclosure changed", 0.016)
	_check(fx.entries.size() == 1 and fx.entries.has(7) and fx.entries[7].privateToken != 0,
			"private alias survives disclosure")
	for arm in pair: arm.client_dummies.remove(1)
	_compare(pair, "private alias withdrawn", 0.016)
	_check(fx.entries.is_empty(), "private lifetime retired")

func _compare_lifetimes(pair: Array, stage: String) -> void:
	_compare(pair, stage, 0.016)
	_check(pair[0].entries.keys() == pair[1].entries.keys(), stage + " order")
	_check(var_to_bytes(pair[0].history) == var_to_bytes(pair[1].history), stage + " events")

func _withdraw(pair: Array, private_first: bool) -> void:
	for tick in 6: _compare_lifetimes(pair, "warm %d" % tick)
	if not failures.is_empty(): return
	var fx = pair[1]
	var clocks := {}
	for id in [1, 2, 3, 4, 6, 8]:
		clocks[id] = fx.entries[id].runtime.clock.frames
	if private_first:
		for arm in pair: arm.client_dummies.remove(1)
		_compare_lifetimes(pair, "withdraw private alias first")
		_check(not fx.entries.has(7) and fx.entries.size() == 7 and fx.entries[5].runtime == null,
				"only private alias retires")
		for id in clocks:
			_check(fx.entries[id].runtime.clock.frames == clocks[id] + 1, "single step %d" % id)
	else:
		for arm in pair: arm.world.set_meta(&"redisclose", true)
		_compare_lifetimes(pair, "disclosure during callback")
		_check(fx.entries.has(7) and fx.entries.has(9) and fx.entries[9].runtime == null,
				"private alias and new public reservation")
		for id in [4, 6, 8]:
			_check(not fx.entries.has(id), "old disclosure after callback %d" % id)
		_compare_lifetimes(pair, "new disclosure takes effect")
		_check(fx.entries.keys() == [7, 9] and fx.entries[9].runtime != null
				and fx.entries[9].binding == fx.world.instances[1], "new public owner and private alias")

func _interrupt_records(pair: Array) -> void:
	for tick in 6: _compare_lifetimes(pair, "record warmup %d" % tick)
	if not failures.is_empty(): return
	# A custom dummy disables type-scoped visual updates. Obtain the
	# ordinary public proof explicitly before testing the record walk.
	var admitted: Dictionary = pair[1]._phase_admission(1, 0)
	_check(admitted.has("partial_members") and admitted.partial_members.has(8), "record proof")
	for arm in pair:
		var source: Dictionary = arm.world.desired[1].object
		arm.client_dummies.interrupt = func(): source.clientKnownLifetime += 1
	_compare_lifetimes(pair, "disclosure at private record")
	var retired := []
	for event in pair[1].history:
		if event.get("stage") == "retired": retired.append(event.effectId)
	# Private record 7 is the last call before public record 8. The new
	# disclosure must be observed in records, before visual updates begin.
	_check(retired.find(8) >= 0 and retired.find(8) < retired.find(1), "obsolete proof after alias check")
	_compare_lifetimes(pair, "withdraw pending reservation")
	_check(pair[1].entries.keys() == [7], "private alias after interruption")

func _release_pair(pair: Array) -> void:
	for fx in pair:
		var world: Node = fx.world
		fx.close()
		world.free()

func _custom_reader(pair: Array) -> void:
	for tick in 6: _compare_lifetimes(pair, "reader warmup %d" % tick)
	if not failures.is_empty(): return
	var before: int = pair[1].entries[3].runtime.state.programRemainingCc
	for arm in pair:
		arm.entries[3].runtime.phase.clock_host_position = func(_actor): return null
	_compare_lifetimes(pair, "missing program host from custom reader")
	_check(pair[1].entries[3].runtime.state.programRemainingCc == before, "updated without a host")

func _check_mixed() -> void:
	var pair := [_mixed(false), _mixed(true)]
	_partial(pair)
	_release_pair(pair)
	for private_first in [true, false]:
		pair = [_mixed(false), _mixed(true)]
		_withdraw(pair, private_first)
		_release_pair(pair)
	pair = [_mixed(false, true), _mixed(true, true)]
	_interrupt_records(pair)
	_release_pair(pair)
	pair = [_mixed(false), _mixed(true)]
	_custom_reader(pair)
	_release_pair(pair)
	await process_frame
	if failures.is_empty(): print("Partial duration checks passed ", comparisons)
	else: printerr(failures)
	quit(0 if failures.is_empty() else 1)
