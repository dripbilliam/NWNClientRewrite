extends SceneTree

# Regression trace recorded on main 039cc375 with the accepted release engine.
# Use --motion-bench only for an isolated CPU comparison. Check activity and
# display policy before collecting live frame times separately.
const EXPECTED := "1e469130de43ce0907061d2a565bc2512e42a4e2f34967b1cae428a0969eb91a"
const BENCH_EXPECTED := "0924411fb927b4ccc49ff6bbfb4c4eb306f2b1c7ff8f1160dcd9f26d00166c7d"
const Motion := preload("res://systems/network_motion.gd")
const Kernel := preload("res://systems/native_render/particle_kernel.gd")
const CLIPS := [2, 3, 4, 78, 79, 84, 85, 86, 87]
const COUNT := 48
const FRAMES := 64
const BATCHES := 12

var failures := 0
var transcript := HashingContext.new()
var current: Motion
var emitted := 0
var batches := 0
var intervention := 0
var future := 0
var notifications := 0
var benchmark_batches := 0

func _check(ok: bool, message: String) -> void:
	if not ok:
		failures += 1
		push_error(message)

func _record(value: Variant) -> void:
	transcript.update(var_to_bytes(value))

func _seed(moving: int) -> Motion:
	var motion := Motion.new()
	motion.use_native_batch = true
	motion.stock_gait_presentation = true
	motion.track_display_changes = true
	for id in range(1, COUNT + 1):
		var origin := Vector3(0, id, 0)
		var row := motion.ensure(id, {"position":origin, "walkRate":2300.0, "runRate":5100.0,
			"animation":CLIPS[(id - 1) % CLIPS.size()] if id <= moving else 0})
		if id <= moving:
			row.active = true
			row.path = [origin + Vector3(256, 32, 0)]
			row.script = id % 2
			row.factor = 1.125
		else:
			row.targetOrientation = Vector3.UP if id % 2 else Vector3.RIGHT
	return motion

func _positions(rows: Array) -> void:
	var previous := 0
	for row: Dictionary in rows:
		_check(row.id > previous and current.position_change_is_current(row), "Stale or unordered receipt")
		previous = row.id
	if intervention == 1:
		_check(rows[0].id == 2, "A replaced earlier owner escaped pending validation")
	if intervention == 3:
		_check(rows[0].update == 3, "Outer notification escaped a nested update")
	emitted += rows.size()
	batches += 1
	_record(["positions", rows])

func _target(target: int) -> Vector3:
	_record(["target", target, intervention])
	if intervention == 0:
		intervention = 1
		current.objects[1] = current.objects[1].duplicate(true)
		var replacement: Dictionary = current.objects[future].duplicate(true)
		replacement.path = [replacement.position + Vector3(0, -256, 0)]
		replacement.script = 1
		current.objects[future] = replacement
	elif intervention == 2:
		intervention = 3
		current.update(0.007)
		_snapshot()
	return current.objects[target].position

func _snapshot() -> void:
	_record([current.objects, current.evaluation_snapshot(), current.native_batch_counts,
		current.support_snapshot(), current.last_delta_ms, current.remainder_ms,
		current.has_complete_display_changes, current.take_display_xy_changes(),
		current.take_display_pose_changes(), emitted, batches])

func _exercise(moving: int) -> void:
	current = _seed(moving)
	emitted = 0
	batches = 0
	intervention = 0
	future = moving - 1
	current.objects[3].facingTarget = 2
	current.objects[4].path = [Vector3(0.001, 4, 0), Vector3(0.001, 5, 0), Vector3(-1, 5, 0)]
	current.objects[5].path = [Vector3(-0.012, 5, 0)]
	current.objects[6].correction = 90
	current.objects[6].render.x = -0.75
	if moving < COUNT:
		current.objects[42].orientation = Vector3(0.0, -1, 0)
		current.objects[42].targetOrientation = Vector3(-0.0, -1, 0)
		current.objects[43].correction = 115
		current.objects[43].render.x = 0.5
		current.objects[44].facingTarget = 4
	current.facing_target_query = _target
	current.positions_changed.connect(_positions)
	var finished := 0
	var crossed := false
	for dt: int in [16, 17, 0, 1, 33, 120, 16, 250, 500, 16, 16, 17]:
		current.update(dt / 1000.0)
		_snapshot()
		if intervention == 1:
			_check(current.native_batch_counts.y == moving, "Native path coverage")
			_check(current.objects[future].position.y < future, "Stale future path calculation")
			_check(batches == 1, "First movement batch")
			intervention = 2
		elif intervention == 3:
			_check(batches == 2, "Nested update must emit exactly once")
			intervention = 4
		crossed = crossed or current.objects[4].cursor > 0
		for id in current.objects:
			if current.objects[id].get("finished", false): finished += 1
			current.finish_frame(id)
	_check(crossed and finished >= 1 and intervention == 4, "Incomplete movement coverage")
	_record([current.objects, finished])
	print("MOTION_CASE moving=", moving, " emitted=", emitted, " batches=", batches, " finished=", finished)
	current.positions_changed.disconnect(_positions)
	current.facing_target_query = Callable()
	current = null

func _count(rows: Array) -> void:
	notifications += rows.size()
	benchmark_batches += 1

func _bench() -> void:
	var motion := _seed(COUNT)
	motion.collect_diagnostics = false
	motion.positions_changed.connect(_count)
	var samples := []
	var digest := HashingContext.new()
	digest.start(HashingContext.HASH_SHA256)
	for batch in range(-1, BATCHES):
		var start := Time.get_ticks_usec()
		for frame in FRAMES:
			motion.update(1.0 / 60.0)
			motion.take_display_xy_changes()
			motion.take_display_pose_changes()
		var elapsed := Time.get_ticks_usec() - start
		if batch >= 0: samples.append(elapsed)
		digest.update(var_to_bytes([motion.objects, notifications, benchmark_batches]))
	_check(benchmark_batches == FRAMES * (BATCHES + 1) and notifications == benchmark_batches * COUNT,
		"Benchmark notifications")
	motion.positions_changed.disconnect(_count)
	var sorted := samples.duplicate()
	sorted.sort()
	var checksum := digest.finish().hex_encode()
	_check(checksum == BENCH_EXPECTED, "Movement or notifications changed during benchmark")
	print("MOTION_BENCH notifications=", notifications, " batches=", benchmark_batches,
		" sha256=", checksum, " median_us_per_update=",
		(sorted[5] + sorted[6]) / (2.0 * FRAMES), " samples_us=", samples)

func _initialize() -> void:
	if not Kernel.enabled() or not Kernel.available() or not ClassDB.class_has_method(&"NwnParticleKernel", Motion.NATIVE_MOTION_VALUES):
		push_error("Missing native typed motion")
		quit(2)
		return
	transcript.start(HashingContext.HASH_SHA256)
	_exercise(15)
	_exercise(48)
	var checksum := transcript.finish().hex_encode()
	_check(checksum == EXPECTED, "Motion state or ordered notification changed")
	if failures == 0 and OS.get_cmdline_user_args().has("--motion-bench"): _bench()
	print("MOTION_SCALE sha256=", checksum, " failures=", failures)
	quit(0 if failures == 0 else 1)
