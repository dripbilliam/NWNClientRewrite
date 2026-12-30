extends SceneTree

# Compare the session's exact stock readers with the regular per-row observer.
const Runtime := preload("res://systems/native_render/native_scene_visibility_runtime.gd")
const World := preload("res://systems/native_render/live_world_pending_appearances.gd")
const GameplayUi := preload("res://systems/native_gameplay_ui.gd")
const Template := preload("res://systems/native_render/model_template.gd")
const Fields := preload("res://systems/native_render/native_creature_visibility_fields.gd")
const Tiles := preload("res://systems/native_data/native_tile_visibility.gd")

class Clock extends RefCounted:
	func reveal_timing() -> Dictionary:
		return {"available":true, "snapshot_us":200000}

class Client extends RefCounted:
	var world := World.new()
	var gameplay_ui := GameplayUi.new()
	var native_clock_runtime := Clock.new()
	var epoch := 3
	var connection := 7
	var closing := false
	var reads := 0
	var notifications := 0
	func native_text_connection() -> Variant:
		reads += 1
		return connection if not closing else null
	func native_tab_reveal_changed(owner: Node, id: int, _instance: Node3D, phase: int) -> void:
		if owner == world and id == 1 and phase == 0:
			notifications += 1
			world.retiring = true

var failures := 0
var checks := 0

func _check(ok: bool, message: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		push_error(message)

func _numbers() -> void:
	for value in [-2147483649, -2147483648, -1, 0, 1, 4294967295, 4294967296, 9007199254740991,
			-0.0, 1.0, 1.5, INF, NAN, true, "1", null]:
		var integer: bool = (value is int or value is float) and is_finite(float(value)) and float(value) == floor(float(value))
		_check(Fields.uint(value) == (integer and value >= 0 and value <= 4294967295), "Unsigned field " + str(value))
		_check(Tiles._integer(value, -2147483648, 4294967295) ==
			(integer and value >= -2147483648 and value <= 4294967295), "Tile field " + str(value))

func _sample(stock: bool) -> Array:
	var client := Client.new()
	var world := client.world
	world.process_mode = Node.PROCESS_MODE_DISABLED
	world.generation = client.epoch
	world.area_id = 9
	root.add_child(world)
	var runtime := Runtime.new()
	var ports := {"scope_current_is_pure":true}
	if stock:
		ports.merge({"motion_world":World, "motion_ui":GameplayUi, "motion_text":GameplayUi.TextOwner})
	_check(runtime.configure(client, ports).available, "Runtime configuration")
	var rows := []
	for id in [1, 2, 3]:
		var token := "motion-" + str(id)
		var source := {"id":id, "objectType":5, "areaId":9, "nativeLifetime":1, "clientKnownLifetime":1,
			"replicated":{"position":[9.95,5.0,1.0], "animation":2, "walkRate":1000.0, "runRate":1000.0},
			"appearance":{"appearance":1}, "playerState":{"visibility":{}},
			"nativeClockOwner":{"version":1, "source":"native-client-clock-owner-v1", "epoch":4,
				"connection":7, "physicalCurrent":true, "physicalToken":token}}
		runtime.lifecycle({"version":2, "objectId":id, "objectType":5, "operation":"create",
			"ownership":"new", "physicalToken":token, "lifecycleEpoch":4, "constructionCertified":true,
			"aiRegistrationCertified":true, "constructionHistoryComplete":true})
		rows.append(source)
		client.gameplay_ui.text.objects[id] = source
	world.receive(rows, 1)
	var motion := world.motion
	for id in [1, 2, 3]:
		var state: Dictionary = motion.objects[id]
		state.path = [Vector3(19,5,1)]
		state.active = true
		state.script = 1
	var action := {"next":""}
	var retained := []
	var early := func(batch: Array):
		retained.assign(batch.duplicate(true))
		var next: String = action.next
		action.next = ""
		match next:
			"nested": motion.update(0.1)
			"copy": motion.objects[2] = motion.objects[2].duplicate(true)
			"stale": batch[1].motion_epoch -= 1
	motion.positions_changed.connect(early)
	var data := {"area":{"id":9, "width":2, "height":1, "fields":{"8":0}}, "controlledId":1,
		"objects":rows, "removedObjectIds":[], "bridgeMode":"delta"}
	var bound := runtime.accepted_world(data)
	var observed := []
	if not bound.available:
		_check(false, "Visibility binding " + str(bound))
	else:
		client.reads = 0
		motion.update(0.1)
		_check(client.reads == 1 if stock else client.reads >= 3, "Connection reads " + str(client.reads))
		_check(runtime.stats.position_events == 3, "All three original positions observed")
		var first: Dictionary = runtime.snapshot().bridge.owner
		observed.append(first)
		_check(first.members[0].tiles == [1] and first.members[0].position_native[0] > 10, "Native seam crossing")
		runtime._motion_signal(retained, weakref(motion))
		_check(runtime.stats.position_events == 3, "Retained rows rejected outside the emitter")
		for op in ["nested", "copy", "stale"]:
			action.next = op
			var op_before: int = runtime.stats.position_events
			motion.update(0.1)
			_check(runtime.stats.position_events - op_before == (3 if op == "nested" else 2), op)
			observed.append(runtime.snapshot().bridge.owner)
		var known: Dictionary = client.gameplay_ui.text.objects
		known[2] = rows[1].merged({"clientKnownLifetime":2}, true)
		var previous: int = runtime.stats.position_events
		motion.update(0.1)
		_check(runtime.stats.position_events == previous + 2, "Replaced UI lifetime rejected")
		known[2] = rows[1]
		world.desired[2].object = rows[1].merged({"nativeLifetime":2}, true)
		var writes: int = runtime.snapshot().bridge.owner.stats.position_updates
		motion.update(0.1)
		_check(runtime.snapshot().bridge.owner.stats.position_updates == writes + 2, "Replaced desired lifetime rejected")
		world.desired[2].object = rows[1]
		previous = runtime.stats.position_events
		client.connection += 1
		motion.update(0.1)
		client.connection -= 1
		_check(runtime.stats.position_events == previous, "Retired session rejected")
		world.generation += 1
		motion.update(0.1)
		world.generation -= 1
		_check(runtime.stats.position_events == previous, "Area generation changed")
		known[1] = rows[0].merged({"clientKnownLifetime":2}, true)
		motion.update(0.1)
		known[1] = rows[0]
		_check(runtime.stats.position_events == previous, "Controlled UI lifetime changed")
		# A real reveal setter can retire the world while the first row is in flight.
		var visual := Template.Placement.new()
		world.add_child(visual)
		world.instances[1] = visual
		world.installed[1] = world.desired[1].key
		data.area.fields["8"] = 1
		data.objects = []
		_check(runtime.accepted_world(data).available, "Enable tile gates without changing previous reveal")
		motion.update(0.1)
		_check(client.notifications == 1 and world.retiring and runtime.stats.position_events == previous + 1,
			"Stop before the next actor when a reveal callback retires the world")
		observed.append(runtime.snapshot().bridge.owner)
	motion.positions_changed.disconnect(early)
	runtime.close()
	world.free()
	client.gameplay_ui.free()
	return observed

func _initialize() -> void:
	_run.call_deferred()

func _run() -> void:
	_numbers()
	var reference := _sample(false)
	var stock := _sample(true)
	_check(not stock.is_empty() and var_to_bytes(reference) == var_to_bytes(stock), "Owner receipts differ")
	print("Alloy position visibility checks=", checks, " failures=", failures)
	quit(0 if failures == 0 else 1)
