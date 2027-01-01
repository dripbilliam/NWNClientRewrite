extends "res://native_session_world.gd"

var issue := ""
var rejected := 0
var verified := 0
var deliveries := []
var outbound := []
var check_context := false
var captures := 0
var validations := 0
var trace_token := 0

# Only the UI and settings boundary is needed for same-area session commits.
class ReceiptUi extends RefCounted:
	signal options_requested
	var generation := 5
	var area_id := 7
	var controlled_id := 1
	var desktop
	var native_scope := [4,5,7,1]
	var radial_preferences := {}
	var show_blockers_enabled := false
	var updates := 0
	var at_preferences: Callable

	func update_world(_epoch: int, _area: int, _controlled: int, _objects: Array, _removed: Array,
			_inventory: Dictionary, _header: Dictionary) -> void:
		updates += 1

	func set_radial_preferences(_preferences: Dictionary) -> void:
		if at_preferences.is_valid():
			var callback := at_preferences
			at_preferences = Callable()
			callback.call()

func raw_snapshot_context() -> Dictionary:
	captures += 1
	return super.raw_snapshot_context()

func raw_snapshot_current(snapshot: Dictionary, context: Dictionary) -> bool:
	validations += 1
	return super.raw_snapshot_current(snapshot, context)

# Synthetic trace handles exercise parent selection with the recorder off.
func _snapshot_wire_trace() -> int:
	if check_context and snapshot_wire_depth > 0: return trace_token
	return super._snapshot_wire_trace()

func _initialize() -> void:
	call_deferred("_test_receipts")

func _verify(ok: bool, label: String) -> void:
	verified += 1
	if not ok:
		rejected += 1
		push_error(label)

func fail(reason: String) -> void:
	issue = reason

# Observe the session's outputs without connecting to a server or loading a UI.
func send(value: Dictionary) -> void:
	outbound.append(value.duplicate(true))
	if value.kind == "raw-world-accepted":
		_verify(snapshot_commit_running and accepted_raw_serial == value.serial and raw_world.is_empty(), "ACK after base acceptance")
		deliveries.append("ack")

func entity_api_movement(message: Dictionary) -> void:
	deliveries.append([int(message.records[0].revision), message.records.size()])

# Replace renderer admission only at the same seam as ui_header_check.
# Keep the real session tail, including its context check and ACK.
func apply_raw_snapshot(snapshot: Dictionary, presentation: Dictionary) -> void:
	if check_context:
		super.apply_raw_snapshot(snapshot, presentation)
		return
	_verify(snapshot.trusted_entry_wire and snapshot_commit_running and snapshot_wire_depth > 0, "Wire commit")
	_verify(accepted_raw_serial == 9 and outbound.is_empty(), "No premature ACK")
	_verify(is_same(presentation.ui, accepted_raw_ui) and snapshot_reuses_lamps(presentation.area.placeableLights), "Restored base")
	_verify(presentation.objects.size() == 1 and presentation.objects[0].rawMotionRevision == 8 \
			and world.motion_revisions.get(1) == 8, "Ordered chunk and motion")
	deliveries.append("commit")
	finish_raw_snapshot_tail(snapshot, raw_snapshot_context(), presentation)

func _wire(messages: Array) -> void:
	var bytes := PackedByteArray()
	for message in messages:
		bytes.append_array((JSON.stringify(message) + "\n").to_utf8_buffer())
	var decoded := frames.feed(bytes, true)
	_verify(frames.failure.is_empty() and frames.pending.is_empty() and decoded.size() == messages.size(), "Complete frames")
	dispatch_protocol_messages(decoded, frames.last_frame_sizes)

func _record(id: int, revision: int, lifetime: int = 1) -> Dictionary:
	return {"id":id, "revision":revision, "clientKnownLifetime":lifetime, "rawMotionMirror":true,
			"changes":{"position":[revision,2,0]}, "initial":{}}

func _movement(rows: Array) -> Dictionary:
	return {"kind":"movement", "connection":4, "generation":5, "areaId":7, "records":rows}

func _delta(serial: int) -> Array:
	var scope := {"connection":4, "generation":5, "serial":serial}
	var begin := scope.merged({"kind":"raw-world-begin", "count":1, "data":{"bridgeMode":"delta",
			"bridgeBaseSerial":serial-1, "bridgeReuseArea":true, "bridgeReuseUi":true, "controlledId":1}})
	var actor := {"id":745, "objectType":5, "areaId":7, "nativeLifetime":6, "clientKnownLifetime":1,
			"appearance":{"appearance":0}, "replicated":{"position":[serial,4,1], "animation":0}}
	return [begin, scope.merged({"kind":"raw-world-chunk", "objects":[actor]}), scope.merged({"kind":"raw-world-end"})]

func _test_context() -> void:
	check_context = true
	issue = ""
	initialized = true
	var ui := ReceiptUi.new()
	ui.options_requested.connect(open_game_options)
	gameplay_ui = ui
	render_settings = ui
	render_menu = ui
	registry = Registry.new()
	transition_targets = preload("res://systems/native_render/transition_targets.gd").new()
	transition_targets.configure(registry, world.area_id)
	world.set_meta(&"alloy_world_output", true)
	captures = 0
	validations = 0
	outbound.clear()
	for serial in range(11,27):
		trace_token = 1000 + serial
		_wire(_delta(serial))
		_verify(_trace_raw_parent == 0 and accepted_raw_serial == serial and outbound.size() == serial - 10 \
				and outbound.back().serial == serial, "One accepted delta " + str(serial))
	_verify(issue.is_empty() and received == 16 and ui.updates == 16, "Session applied all deltas " + issue)
	_verify(captures == 32 and validations == 128, "Two captures and eight live checks per delta")
	print("BRIDGE_RECEIPT_CONTEXT deltas=",received," captures=",captures," checks=",validations)

	var snapshot := {"connection":4, "serial":26}
	var context := raw_snapshot_context()
	for field in context:
		var changed := context.duplicate()
		changed[field] = not context[field] if context[field] is bool else context[field] + 1
		_verify(not raw_snapshot_current(snapshot, changed), "Changed context " + field)
	gameplay_ui = ReceiptUi.new()
	_verify(not raw_snapshot_current(snapshot, context), "UI replaced within the same scope")
	gameplay_ui = null
	_verify(raw_snapshot_current(snapshot, raw_snapshot_context()), "Absent UI sentinels")
	gameplay_ui = ui
	var original_world: Variant = world
	world = null
	_verify(raw_snapshot_current(snapshot, raw_snapshot_context()) and not raw_snapshot_current(snapshot, context),
			"Absent world sentinels")
	world = original_world

	# A separate read and a stale begin must preserve the accepted parent.
	var parts := _delta(27)
	trace_token = 1027
	_wire([parts[0]])
	trace_token = 9999
	_wire([parts[0].merged({"connection":3},true)])
	_verify(_snapshot_trace_parent(parts[1], 9) == 1027 and _snapshot_trace_parent(parts[2], 9) == 1027 \
			and _snapshot_trace_parent(parts[1].merged({"serial":26},true), 9) == 9, "Header ancestry across reads")
	# A callback starts a new snapshot after accepting 27 but before its ACK.
	var next := _delta(28)
	trace_token = 1028
	ui.at_preferences = func(): deliver_snapshot_wire_message(next[0])
	_wire(parts.slice(1))
	_verify(outbound.size() == 16 and accepted_raw_serial == 27 and _snapshot_trace_parent(next[1], 9) == 1028,
			"Reentrant header supersedes the old acknowledgement")
	_wire(next.slice(1))
	_verify(outbound.size() == 17 and outbound.back().serial == 28 and _snapshot_trace_parent(next[2], 9) == 9,
			"Reentrant snapshot alone acknowledged")
	ui.at_preferences = func(): cancelled_connection = session_connection
	_wire(_delta(29))
	_verify(outbound.size() == 17 and accepted_raw_serial == 29 and issue.is_empty(), "Cancelled session cannot ACK " + issue)
	cancelled_connection = -1
	# The existing ignored-core path can still accept the transport base
	# while the owner context is unchanged. It must not apply any object.
	initialized = false
	var before := received
	_wire(_delta(30))
	_verify(received == before and ui.updates == before and accepted_raw_serial == 30 \
			and outbound.size() == 18 and outbound.back().serial == 30, "Ignored core preserves transport ACK")
	initialized = true
	_wire([_delta(31)[0]])
	cancel_snapshot_preparation()
	_verify(_trace_raw_parent == 0, "Cancellation releases ancestry")
	transition_targets.free()
	transition_targets = null
	registry.free()
	registry = null
	gameplay_ui = null
	render_settings = null
	render_menu = null

func _test_receipts() -> void:
	session_connection = 4
	epoch = 5
	authenticated = true
	raw_serial = 9
	world = World.new()
	world.generation = epoch
	world.area_id = 7
	world.controlled_id = 1
	for id in range(1, 130):
		var actor := {"id":id, "areaId":7, "objectType":5, "nativeLifetime":id, "clientKnownLifetime":1,
				"replicated":{"position":[1,2,0], "orientation":[1,0,0], "animation":0, "walkRate":2, "runRate":4}}
		world.desired[id] = {"key":"actor", "object":actor}
		world.motion.observe(id, actor.replicated, true, actor.replicated)
	var base := {"area":{"id":7,"placeableLights":[{"id":11}]}, "controlledId":1, "ui":{"party":[{"id":1}]}}
	accept_raw_snapshot_base({"generation":5, "serial":9, "data":base}, base)
	var scope := {"connection":4, "generation":5, "serial":10}
	_verify(_snapshot_key(scope) == "c4/g5/s10/t%d" % Engine.get_process_frames(), "Snapshot diagnostic identity")
	_verify(_snapshot_key({"connection":4.0,"generation":5.0,"serial":"private"}).begins_with("c4/g5/s-1/")
			and _wire_number(INF) == -1 and _wire_number(2.5) == -1, "Only numeric wire identities")
	# Adjacent header and chunk both exceed the paired decoder threshold.
	var header := scope.merged({"kind":"raw-world-begin", "count":1, "data":{"bridgeMode":"delta",
			"bridgeBaseSerial":9, "bridgeReuseArea":true, "bridgeReuseUi":true,
			"controlledId":1, "module":{"name":"x".repeat(5000)}}})
	var chunk := scope.merged({"kind":"raw-world-chunk", "objects":[{"id":1, "rawMotionRevision":8,
			"objectType":5, "clientKnownLifetime":1, "name":"Łöwe🍎".repeat(1000)}]})
	_wire([_movement([_record(1,8)]), header, chunk, scope.merged({"kind":"raw-world-end"}),
			_movement([_record(1,9), _record(1,8), _record(1,10,2)])])
	_verify(deliveries == [[8,1], "commit", "ack", [9,1]], "Movement, commit and ACK order with stale rows filtered")
	_verify(outbound == [{"kind":"raw-world-accepted","serial":10,"generation":5}], "One snapshot ACK")
	var stale := _movement([_record(1,11)])
	_wire([stale.merged({"generation":4},true), stale.merged({"areaId":8},true), stale.merged({"connection":3},true)])
	_verify(deliveries.size() == 4 and world.desired[1].object.replicated.position[0] == 9, "Reject stale scope")
	var rows := []
	var expected := [[1,1,9]]
	for id in range(2,130):
		rows.append(_record(id,id+10))
		expected.append([id,1,id+10])
	_wire([_movement(rows)])
	world.generation = 6
	flush_protocol_output()
	_verify(outbound.size() == 1 and world.has_raw_motion_receipts(), "Wrong generation cannot drain receipts")
	world.generation = epoch
	flush_protocol_output()
	flush_protocol_output()
	_verify(issue.is_empty() and outbound.size() == 3 and not world.has_raw_motion_receipts(), "Exactly two movement packets " + issue)
	_verify(deliveries.back() == [12,128], "One callback for remaining owners")
	for first in [0,128]:
		var packet := {"kind":"raw-world-motion-accepted", "generation":5, "areaId":7,
				"rawWorldMotionReceipts":expected.slice(first, first+128)}
		var index := 1 if first == 0 else 2
		_verify(outbound.size() > index and outbound[index] == packet, "Ordered latest receipts at offset " + str(first))
	header.serial = 11
	_wire([header])
	_verify(issue.contains("no accepted base") and accepted_raw_serial == 10 and raw_world.is_empty() \
			and outbound.size() == 3, "Rejected base cannot commit or ACK")
	_test_context()
	world.free()
	world = null
	print("BRIDGE_RECEIPT_CHECK checks=", verified, " failures=", rejected)
	quit(0 if rejected == 0 else 1)
