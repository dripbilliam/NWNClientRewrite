extends SceneTree
# The existing staged receiver always runs Lifetime.matches. Compare its
# observations and ordered effect callbacks against the immediate receiver.
const Perception := preload("res://systems/native_render/perception_visuals.gd")

class World extends Node3D:
	var generation := 3
	var area_id := 42
	var desired: Dictionary = {}

class Sink extends RefCounted:
	var events := []
	var change_later: Dictionary = {}
	var replace_world: World
	var serial := 100
	func apply(id: int, lifetime: int, visual: int) -> int:
		serial += 1
		events.append(["apply", id, lifetime, visual, serial])
		return serial
	func remove(id: int, effect: int) -> void:
		events.append(["remove", id, effect])
		if id == 7 and is_instance_valid(replace_world):
			var next := replace_world.desired.duplicate()
			next.erase(8)
			replace_world.desired = next
			replace_world = null
		if id == 7 and not change_later.is_empty():
			change_later.clientKnownLifetime += 1
			change_later = {}

var checks := 0
var failures := 0

func _check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		push_error(label)

func _sample(staged: bool) -> Array:
	var world := World.new()
	root.add_child(world)
	var sink := Sink.new()
	var owner := Perception.new()
	owner.configure(world, sink.apply, sink.remove)
	var flags := [1.0, 0.0, 0.0]
	var observer := {"id":1, "objectType":5, "nativeLifetime":1, "clientKnownLifetime":1,
			"playerState":{"visibility":{"7":flags, 8:[0,0,1], "9":[true,false,false]}}}
	var a := {"id":7, "objectType":5, "nativeLifetime":2.0, "clientKnownLifetime":3.0, "disclosureLifetime":3}
	var b := {"id":8, "objectType":5, "nativeLifetime":4, "clientKnownLifetime":5}
	var legacy := {"id":9, "objectType":5, "nativeLifetime":6, "disclosureLifetime":7}
	for row in [observer, a, b, legacy]:
		world.desired[row.id] = {"object":row}
	var samples := []
	var receive := func(rows: Array, controlled: int):
		if staged:
			owner.begin_received(rows, controlled)
			while not owner.received_step(): pass
		else:
			owner.receive(rows, controlled)
		samples.append([owner.snapshot(), sink.events.duplicate(true)])
	receive.call([observer], 1)
	receive.call([observer, a, b], 1)
	_check(sink.events.size() == 3 and owner.stats.observations == 6, "Every repeated observation is counted")
	flags[1] = 1.0
	receive.call([a], 1)
	flags[1] = 0.0
	receive.call([a], 1)
	_check(sink.events.size() == 5 and owner.stats.removed == 1, "In-place flags still change the latch")
	a.nativeLifetime = 2
	a.clientKnownLifetime = 3
	receive.call([], 1)
	_check(owner.stats.retired == 0, "Integer and JSON float carriers normalize equally")
	a.nativeLifetime = 2.0
	a.clientKnownLifetime = null
	legacy.disclosureLifetime += 1
	receive.call([], 1)
	_check(owner.stats.retired == 2, "Explicit null overrides alias and a changed alias retires")
	receive.call([a, legacy], 1)
	a.clientKnownLifetime = -1
	receive.call([], 1)
	_check(owner.stats.retired == 2, "Two unavailable canonical values remain equivalent")
	a.erase("clientKnownLifetime")
	receive.call([], 1)
	_check(owner.stats.retired == 3, "Canonical omission restores the alias")
	a.clientKnownLifetime = 3.0
	receive.call([], 99)
	receive.call([observer], 1)
	sink.change_later = b
	a.nativeLifetime = 20.0
	var before: int = owner.stats.retired
	receive.call([], 1)
	_check(owner.stats.retired == before + 2 and b.clientKnownLifetime == 6, "Callback can replace a later lifetime")
	receive.call([observer], 1)
	world.desired.erase(8)
	receive.call([], 1)
	_check(owner.snapshot().entries == 2, "Retire missing actors even on empty deltas")
	# JSON numbers can round adjacent integers to the same float. Compare
	# the actual decoded value and then replace it with a distinct integer.
	const BOUNDARY := 1 << 53
	for number: int in [BOUNDARY - 1, BOUNDARY, BOUNDARY + 1]:
		for carrier in [number, float(number), JSON.parse_string(str(number))]:
			a.clientKnownLifetime = carrier
			receive.call([a], 1)
			var admitted: int = owner.stats.retired
			receive.call([], 1)
			_check(owner.stats.retired == admitted and owner.snapshot().entries == 2,
				"Retain the admitted carrier " + str(number))
			a.clientKnownLifetime = int(carrier)
			receive.call([], 1)
			_check(owner.stats.retired == admitted, "Equivalent integer " + str(number))
			a.clientKnownLifetime = int(carrier) + 1
			receive.call([], 1)
			_check(owner.stats.retired == admitted + 1 and owner.snapshot().entries == 1,
				"Distinct adjacent integer " + str(number))
	# Only the canonical decimal string takes priority over a numeric key.
	var visibility: Dictionary = {"007":[0,1,0], 7:[1,0,0], "7":null}
	observer.playerState.visibility = visibility
	a.clientKnownLifetime = 40
	var count: int = owner.stats.observations
	receive.call([observer], 1)
	_check(owner.stats.observations == count, "Explicit null hides numeric flags")
	visibility.erase("7")
	receive.call([observer], 1)
	_check(owner.stats.observations == count + 1 and sink.events.back()[0] == "apply",
		"Noncanonical key must not replace numeric flags")
	visibility["7"] = [0,1,0]
	receive.call([a], 1)
	_check(sink.events.back()[0] == "remove", "Canonical string overrides integer")
	visibility["7"] = [1,0,0]
	visibility["8"] = [1,0,0]
	world.desired[8] = {"object":b}
	receive.call([observer], 1)
	var old := world.desired
	sink.replace_world = world
	a.nativeLifetime += 1
	before = owner.stats.retired
	receive.call([], 1)
	_check(owner.stats.retired == before + 2 and old.has(8) and not world.desired.has(8),
		"Earlier callback replaced all live owners")
	owner.close()
	samples.append([owner.snapshot(), sink.events])
	world.free()
	return samples

func _initialize() -> void:
	_run.call_deferred()

func _run() -> void:
	var reference := _sample(true)
	var immediate := _sample(false)
	_check(var_to_bytes(reference) == var_to_bytes(immediate), "Staged and immediate perception traces differ")
	print("Alloy perception witness checks=", checks, " failures=", failures)
	quit(0 if failures == 0 else 1)
