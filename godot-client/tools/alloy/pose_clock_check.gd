extends "res://tools/alloy/object_identity_check.gd"

# Drive the session's real primary timer from a deterministic monotonic source.
# The actor may read its snapshot, but must never sample the absolute source.
const SessionClock := preload("res://systems/native_client_clock_runtime.gd")
const Services := preload("res://systems/native_data/client_clock_services.gd")
var native_clock_runtime := SessionClock.new()
var world: World
var epoch := 44
var session_connection := 7
var _waiting := false
var _absolute := 100000
var _reads := 0

func snapshot_transition_waiting() -> bool:
	return _waiting

func _sample() -> int:
	_reads += 1
	return _absolute

func _open_clock() -> void:
	var clocks := Services.new()
	_check(clocks.construct_process(_sample, {"processConstructionKnown":true}).ready, "construct process clock")
	native_clock_runtime.client = self
	native_clock_runtime.services = clocks
	native_clock_runtime.ready = true
	native_clock_runtime.prefix(Engine.get_process_frames())
	var serial := 0
	for event in [{"type":"begin","constructionHistoryComplete":true},
			{"type":"module-info","minutesPerHour":5},{"type":"client-area","areaId":AREA_ID}]:
		serial += 1
		native_clock_runtime.receive({"kind":"native-clock-protocol", "connection":session_connection,
			"version":1, "serial":serial, "history":{"complete":true}, "event":event,
			"scope":{"generation":epoch, "areaId":AREA_ID}})
	_check(native_clock_runtime.diagnostics.unavailable == 0, "clock protocol")

func _advance(milliseconds: int) -> void:
	native_clock_runtime.post_receive()
	_absolute += milliseconds * 1000
	await process_frame
	native_clock_runtime.prefix(Engine.get_process_frames())

func _expect(expected: float, label: String) -> void:
	var reads := _reads
	world.apply_pose(OBJECT_ID, false)
	var actor = world.instances[OBJECT_ID]
	_check(is_equal_approx(actor.renderer_visual_scale(), expected)
		and actor.scale.is_equal_approx(Vector3.ONE * expected)
		and is_equal_approx(actor.rigs.entities[OBJECT_ID].get("wearer_visual_scale", 1.0), expected),
		"%s scale %s wanted %s" % [label, actor.renderer_visual_scale(), expected])
	_check(world.motion.objects[OBJECT_ID].render == Vector3(3,4,1) and actor.position == Vector3(3,1,-4),
		label + " altered motion")
	_check(_reads == reads, label + " sampled another clock")

func _exercise_clock(row: Dictionary) -> void:
	_open_clock()
	var timer = native_clock_runtime.actor_visual_timer(world)
	if not _check(timer != null and timer == native_clock_runtime.services._timers.world, "active primary timer"): return
	_check(timer.set_time(14, timer.day_length - 500).ready, "calendar setup")
	var changed := row.duplicate(true)
	var scale_x := {"type":1,"duration":1,"value":2.0,"target":1.0,"parameter":2.0}
	changed.replicated.visualTransform = {"entries":[{"key":0,"value":{"channels":[scale_x]}}]}
	_waiting = true
	world.receive_delta([changed], [], OBJECT_ID)
	_expect(1.0, "transition holds new curve")
	_waiting = false
	epoch += 1
	_check(native_clock_runtime.actor_visual_timer(world) == null, "stale generation")
	epoch -= 1
	_expect(1.0, "curve origin")
	await _advance(500)
	_expect(1.25, "calendar rollover")
	_check(timer.pause().ready, "pause")
	await _advance(1200)
	_expect(1.25, "paused world")
	_check(timer.unpause().ready, "resume")
	await _advance(500)
	_expect(1.5, "resumed world")
	world.receive_delta([changed.duplicate(true)], [], OBJECT_ID)
	_expect(1.5, "repeated transform")
	await _advance(1000)
	_expect(2.0, "curve end")
	world.receive_delta([row], [], OBJECT_ID)
	_expect(1.0, "transform removed")
	world.receive_delta([changed], [], OBJECT_ID)
	_expect(1.0, "fresh curve")
	await _advance(500)
	_expect(1.25, "fresh curve advanced")
	world.receive_delta([row], [], OBJECT_ID)
	await _advance(500)
	_expect(1.0, "in-flight reset")
	_check(native_clock_runtime.diagnostics.unavailable == 0, "clock history")
	native_clock_runtime.post_receive()

func _run() -> void:
	var presenter := Presenter.new()
	world = _world(epoch, presenter)
	var row := {"id":OBJECT_ID,"objectType":5,"areaId":AREA_ID,
		"nativeLifetime":6,"clientKnownLifetime":15,"appearance":{"appearance":0},
		"replicated":{"position":[3,4,1],"animation":0}}
	await _prepare(world, row)
	await _adopt(world)
	if _check(_admitted(world, presenter), "admitted gameplay actor"):
		await _exercise_clock(row)
	native_clock_runtime.close()
	world.close()
	world.free()
	presenter.free()
	await process_frame
	if not _failed: print("Alloy pose clock verified")
	quit(1 if _failed else 0)
