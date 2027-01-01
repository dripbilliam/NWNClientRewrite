extends "res://native_session_world.gd"

var issue := ""
var rejected := 0
var verified := 0
var deliveries := []
var outbound := []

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
	world.free()
	world = null
	print("BRIDGE_RECEIPT_CHECK checks=", verified, " failures=", rejected)
	quit(0 if rejected == 0 else 1)
