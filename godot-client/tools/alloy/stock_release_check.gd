extends SceneTree

# Exercise the live map writers and the real queue without a UI, renderer or socket.
const Gameplay := preload("res://systems/native_gameplay_ui.gd")
const Desktop := preload("res://systems/native_game_desktop.gd")
const Retirement := preload("res://systems/native_data/data_retirement.gd")
const ACTOR := 0x80000031
var ui := Gameplay.new()
var desktop := Desktop.new()
var host := Node.new()
var service := Retirement.new()
var live: Dictionary
var before: Dictionary
var previous_header := {"area":{"id":7}, "journal":{"entries":[{"text":"old"}]}}
var next_header: Dictionary
var old_bytes: PackedByteArray
var live_bytes: PackedByteArray
var packet: Dictionary
var retired := []
var start_frame := -1
var checks := 0
var failures := 0

func _check(ok: bool, reason: String) -> bool:
	checks += 1
	if not ok:
		failures += 1
		push_error(reason)
	return ok

func _raw(value: Variant) -> bool:
	if value is Dictionary:
		for key in value:
			if not key is String or not _raw(value[key]): return false
		return true
	if value is Array:
		for element in value:
			if not _raw(element): return false
		return true
	return typeof(value) in [TYPE_NIL, TYPE_BOOL, TYPE_INT, TYPE_FLOAT, TYPE_STRING]

func _row(id: int, life: int = 1) -> Dictionary:
	return {"id":float(id), "objectType":5, "areaId":7, "nativeLifetime":life,
		"clientKnownLifetime":life, "replicated":{"position":[1.0, 2.0, 3.0]}}

func _retired(_context: Dictionary, witness: Array) -> void:
	var id := int(witness[0])
	retired.append(id)
	_check(is_same(desktop.objects.get(id), before.get(id)), "Old disclosure missing inside retirement callback")

func _setup() -> void:
	# Let the real service publish its ancestor metadata, but poll it by hand.
	host.process_mode = Node.PROCESS_MODE_DISABLED
	root.add_child(host)
	var branch := Node.new()
	host.add_child(branch)
	branch.add_child(desktop)
	desktop.owner_ui = ui
	ui.generation = 3
	ui.area_id = 7
	ui.controlled_id = ACTOR
	ui._snapshot_disclosures([_row(ACTOR), _row(2), _row(3), _row(4)], false)
	live = ui.text.objects
	before = live.duplicate()
	old_bytes = var_to_bytes([before, previous_header])
	desktop.set_world(3, 7, ACTOR, live, previous_header)
	ui.speech_source_retired.connect(_retired)
	var successor := _row(ACTOR, 2)
	var equal_copy: Dictionary = live[4].duplicate(true)
	var incoming := [successor, live[3], equal_copy, _row(5)]
	var removed := [2.0, 99.0]
	desktop.retain_delta_rows(incoming, removed)
	_check(desktop.raw_data_retirements == 0, "Missing queue counted as a release")
	host.add_child(service)
	desktop.raw_data_retirement_enabled = false
	desktop.retain_delta_rows(incoming, removed)
	_check(desktop.raw_data_retirements == 0 and service.deferred.is_empty(), "Disabled release submitted work")
	desktop.raw_data_retirement_enabled = true
	desktop.retain_delta_rows(incoming, removed)
	_check(is_same(desktop.objects, live) and is_same(desktop.state, previous_header)
		and var_to_bytes([live, desktop.state]) == old_bytes, "Retention changed the map or header")
	if not _check(desktop.raw_data_retirements == 1 and service.deferred.size() == 1
		and service.deferred[0].payloads.size() == 1, "Expected one queued packet"): return
	packet = service.deferred[0].payloads[0]
	if not _check(packet.size() == 2 and packet.get("ui_rows") is Array
		and is_same(packet.get("ui_header"), previous_header) and _raw(packet), "Unexpected release payload"): return
	var rows: Array = packet.ui_rows
	_check(rows.size() == 3 and is_same(rows[0], before[ACTOR]) and is_same(rows[1], before[4])
		and is_same(rows[2], before[2]), "Expected old replacement, equal-but-distinct row and removal only")
	ui._update_disclosures(incoming, removed)
	next_header = {"area":previous_header.area, "journal":{"entries":[{"text":"current"}]}}
	desktop.set_world(3, 7, ACTOR, ui.text.objects, next_header)
	_check(retired == [2, ACTOR], "Wrong disclosure retirement order or duplicate notification")
	_check(is_same(ui.text.objects, live) and is_same(desktop.objects, live) and live.size() == 4
		and is_same(live.get(ACTOR), successor) and not live.has(2) and is_same(live.get(3), before[3])
		and is_same(live.get(4), equal_copy) and is_same(live.get(5), incoming[3]), "Wrong live delta membership")
	_check(desktop.raw_data_retirements == 1 and is_same(desktop.state, next_header),
		"Same-map desktop publication retained a second packet or failed to replace the header")
	live_bytes = var_to_bytes([live, next_header])

func _finish() -> void:
	service.close()
	var status := service.snapshot()
	_check(service.closed and status.pending == 0 and status.completed == 1 and status.submitted == 1
		and status.worker_payloads == 1 and status.shutdown_payloads == 0 and status.min_release_frames == 2
		and status.threads.size() == 1 and not status.threads.has(OS.get_main_thread_id()), "Worker did not drain after two frames")
	# Only inspect the worker's wrapper after close has joined its task.
	_check(packet.is_empty(), "Worker retained its wrapper")
	desktop.retain_delta_rows([_row(ACTOR, 3)], [3])
	_check(desktop.raw_data_retirements == 1 and service.snapshot().pending == 0, "Closed queue accepted a delta")
	_check(var_to_bytes([before, previous_header]) == old_bytes, "Worker mutated an old borrowed graph")
	_check(is_same(desktop.objects, live) and is_same(ui.text.objects, live)
		and is_same(desktop.state, next_header) and is_same(previous_header.area, next_header.area)
		and var_to_bytes([live, next_header]) == live_bytes, "Worker mutated the live map or shared header data")

func _process(_delta: float) -> bool:
	var frame := Engine.get_process_frames()
	if start_frame < 0:
		start_frame = frame
		_setup()
	var age := frame - start_frame
	service.poll()
	if age < 2:
		_check(service.tasks.is_empty() and service.stats.submitted == 0 and service.deferred.size() == 1
			and not packet.is_empty(), "Packet released too early at age " + str(age))
		if failures == 0: return false
		service.close()
	else:
		_finish()
	host.free()
	ui.free()
	print("STOCK_RELEASE_CHECK checks=", checks, " failures=", failures)
	quit(0 if failures == 0 else 1)
	return false
