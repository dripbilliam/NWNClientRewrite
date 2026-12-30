extends SceneTree

# Data-only differential for both world-delta visibility observations.
# The game clock, field owners, UI and scene observer use the same fixture
# as motion_visibility_check. Neither movement nor rendering is advanced.
const Runtime := preload("res://systems/native_render/native_scene_visibility_runtime.gd")
const World := preload("res://systems/native_render/live_world_pending_appearances.gd")
const GameplayUi := preload("res://systems/native_gameplay_ui.gd")
const Template := preload("res://systems/native_render/model_template.gd")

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

func _writes(runtime: Runtime) -> int:
	return runtime._bridge._owner.stats.position_updates

func _capture(runtime: Runtime, trace: Array) -> void:
	var snap := runtime.snapshot()
	trace.append([snap.bridge.owner, snap.stats, snap.fields, runtime._references.duplicate(true)])

func _sample(stock: bool) -> Array:
	var client := Client.new()
	var world := client.world
	world.process_mode = Node.PROCESS_MODE_DISABLED
	world.generation = client.epoch
	world.area_id = 9
	root.add_child(world)
	var runtime := Runtime.new()
	var ports := {}
	if stock:
		ports.merge({"scope_current_is_pure":true, "motion_world":World, "motion_ui":GameplayUi, "motion_text":GameplayUi.TextOwner})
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
		world.desired[id] = {"object":source, "key":token}
		world.motion.objects[id] = {"position":Vector3(9.95,5,1)}
	world.controlled_id = 1
	var motion := world.motion
	var known: Dictionary = client.gameplay_ui.text.objects
	var action := {"next":""}
	var early := func(id: int, source: Dictionary):
		if id != 2: return
		var next: String = action.next
		action.next = ""
		match next:
			"nested":
				motion.objects[3].position = Vector3(10,10,2)
				world.instance_state_changed.emit(3, rows[2])
				motion.objects[2].position = Vector3(13,13,2)
			"replace":
				world.desired[id].object = source.merged({"nativeLifetime":2}, true)
	world.instance_state_changed.connect(early)
	var data := {"area":{"id":9, "width":2, "height":2, "fields":{"8":0}}, "controlledId":1,
		"objects":rows, "removedObjectIds":[], "bridgeMode":"delta"}
	var trace := []
	var bound := runtime.accepted_world(data)
	_check(bound.available and _writes(runtime) == 3, "Initial binding")
	if bound.available:
		_capture(runtime, trace)
		var row: Dictionary = rows[1]
		data.objects = [row]
		client.reads = 0
		for step in [[Vector3(9.5,5,-0.0),[0]], [Vector3(9.99995,5,0),[0,1]],
				[Vector3(10,10,2),[0,2,1,3]], [Vector3(10.00005,5,1),[0,1]],
				[Vector3(10.5,5,1),[1]], [Vector3(10.5,5,1),[1]], [Vector3(2,13,1),[2]]]:
			var prior := _writes(runtime)
			motion.objects[2].position = step[0]
			world.instance_state_changed.emit(2, row)
			_check(_writes(runtime) == prior + 1, "State position")
			_check(runtime._bridge._owner._records[2].tiles == step[1], "Inclusive tile order " + str(step))
			_capture(runtime, trace)
			_check(runtime.accepted_world(data).available and _writes(runtime) == prior + 2, "Accepted position, even when unchanged")
			_capture(runtime, trace)
		print("Position stock=", stock, " ordinary connection reads=", client.reads)
		var receipt := runtime._observe(row, "position")
		_check(receipt.available and receipt.accepted and receipt.has("query") and receipt.id == 2, "Full observation result")
		trace.append(receipt)
		var before := _writes(runtime)
		action.next = "nested"
		world.instance_state_changed.emit(2, row)
		_check(_writes(runtime) == before + 2 and runtime._bridge._owner._records[2].tiles == [3], "Nested state followed by fresh outer position")
		motion.objects[2].position = Vector3(1,1,2)
		_check(runtime.accepted_world(data).available and runtime._bridge._owner._records[2].tiles == [0], "Motion changed between deliveries")
		_capture(runtime, trace)
		# An invalid local point must still consult the received coordinates.
		motion.objects[2].position = Vector3(INF,1,2)
		row.replicated.position = [10.0,10.0,5.0]
		world.instance_state_changed.emit(2, row)
		_check(runtime._bridge._owner._records[2].tiles == [0,2,1,3], "Replicated position fallback")
		motion.objects[2].position = Vector3(12,3,2)
		before = _writes(runtime)
		action.next = "replace"
		world.instance_state_changed.emit(2, row)
		_check(_writes(runtime) == before, "Earlier listener replaced desired owner")
		_check(runtime.accepted_world(data).available and _writes(runtime) == before, "Rejected stale accepted row")
		world.desired[2].object = row
		for key in ["nativeLifetime", "clientKnownLifetime"]:
			var stale := row.duplicate(true)
			stale[key] = 2
			world.instance_state_changed.emit(2, stale)
			_check(_writes(runtime) == before, "Reject changed " + key)
		client.connection += 1
		world.instance_state_changed.emit(2, row)
		client.connection -= 1
		_check(_writes(runtime) == before, "Connection mismatch")
		world.generation += 1
		world.instance_state_changed.emit(2, row)
		world.generation -= 1
		_check(_writes(runtime) == before, "Epoch mismatch")
		known[1] = rows[0].merged({"clientKnownLifetime":2}, true)
		world.instance_state_changed.emit(2, row)
		known[1] = rows[0]
		_check(_writes(runtime) == before, "Controlled UI lifetime mismatch")
		world.desired[1].object = rows[0].merged({"nativeLifetime":2}, true)
		world.instance_state_changed.emit(2, row)
		world.desired[1].object = rows[0]
		_check(_writes(runtime) == before, "Controlled world lifetime mismatch")
		var successor := row.merged({"nativeLifetime":2, "clientKnownLifetime":3}, true)
		world.desired[2].object = successor
		known[2] = successor
		world.instance_state_changed.emit(2, successor)
		_check(_writes(runtime) == before + 1 and runtime._references[2][1][2] == 3, "Admit ID reuse")
		data.objects = [row, successor]
		_check(runtime.accepted_world(data).available and _writes(runtime) == before + 2, "Old row cannot displace its successor")
		_capture(runtime, trace)
		var visual := Template.Placement.new()
		world.add_child(visual)
		world.instances[1] = visual
		world.installed[1] = world.desired[1].key
		data.area.fields["8"] = 1
		data.objects = []
		_check(runtime.accepted_world(data).available, "Enable fresh map gates")
		before = _writes(runtime)
		data.objects = [rows[0], successor, rows[2]]
		runtime.accepted_world(data)
		_check(client.notifications == 1 and world.retiring and _writes(runtime) == before + 1, "Reveal callback retires world before second row")
		world.instance_state_changed.emit(2, successor)
		_check(_writes(runtime) == before + 1, "Retired state remains rejected")
		_capture(runtime, trace)
	world.instance_state_changed.disconnect(early)
	runtime.close()
	world.free()
	client.gameplay_ui.free()
	return trace

func _initialize() -> void:
	_run.call_deferred()

func _run() -> void:
	var fallback := _sample(false)
	var stock := _sample(true)
	var expected := var_to_bytes(fallback)
	var actual := var_to_bytes(stock)
	_check(not stock.is_empty() and expected == actual, "Different regular and stock receipts")
	var digest := HashingContext.new()
	digest.start(HashingContext.HASH_SHA256)
	digest.update(actual)
	print("Position receipt checks=", checks, " failures=", failures, " sha256=", digest.finish().hex_encode())
	quit(0 if failures == 0 else 1)
