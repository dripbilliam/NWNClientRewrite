extends SceneTree

# Private, headless #57 arithmetic check. Stage this identical script in each
# isolated project and pass the first run's sha256 as --expected= on the second.
# No asset reads, renderer, game state, network, or frame profiler.
const Motion := preload("res://systems/network_motion.gd")
const FRAMES := 64
const COUNT := 15
const BATCHES := 11
const IDLE := [0, 1, 53, 54]
const MOVING := [2, 4, 2, 3, 4, 78, 79]
const DT := [8, 9, 8, 9, 10, 11, 9, 8, 12, 10, 16, 20, 9, 10, 8, 9]

class Row:
	var delta: Vector3
	var old: Vector3
	var target: Vector3
	var dt: int
	var idle: int
	var moving: int
	var options: Dictionary

var rows: Array[Row] = []
var trace := []
var turns := {}
var failures := []
var checks := 0

func _check(ok: bool, label: String) -> void:
	checks += 1
	if not ok and failures.size() < 12: failures.append(label)

# Preserve every scalar bit and every stored vector component, including -0.
# Compare against calls in the reference project, never a second math model.
func _scalar(value: float) -> PackedByteArray:
	return PackedFloat64Array([value]).to_byte_array()

func _vec(value: Vector3) -> PackedByteArray:
	return PackedVector3Array([value]).to_byte_array()

func _neighbor(x: float, offset: int) -> float:
	var data := PackedFloat32Array([x]).to_byte_array()
	data.encode_u32(0, data.decode_u32(0) + offset)
	return data.decode_float(0)

func _record(label: String, r: Row) -> void:
	var size := Motion.length32(r.delta)
	var normalized := Motion.normalized32(r.delta)
	var step := Motion.facing_step(r.old, r.target, r.idle, r.dt, r.options)
	var moving := Motion.facing_orientation_no_request(r.old, r.target, r.moving, r.dt)
	# The full method is also callable on a moving animation. Compare both
	# outputs to the reference run even if both change together on a candidate.
	var full := Motion.facing_step(r.old, r.target, r.moving, r.dt, r.options)
	_check(full.requests.is_empty() and _vec(full.orientation) == _vec(moving), label + " moving")
	for turn in step.requests:
		turns[turn] = true
	trace.append([label, _vec(r.delta), _vec(r.old), _vec(r.target), r.idle, r.moving, r.dt,
		r.options, _scalar(size), _vec(normalized), step.keys(), _vec(step.orientation),
		_vec(step.target), step.requests.duplicate(), _vec(moving), full.keys(),
		_vec(full.orientation), _vec(full.target), full.requests.duplicate()])

func _edge(label: String, old: Vector3, target: Vector3, index: int) -> void:
	var r := Row.new()
	r.delta = target
	r.old = old
	r.target = target
	var variants := [{}, {"modelType":1,"restored":1}, {"modelType":2,"restored":0},
		{"model":false,"restored":0}, {"modelType":1,"restored":0}, {"restored":1}]
	for dt: int in [0, 1, 8, 10, 16, 20, 33, 100, 500, 1000]:
		r.dt = dt
		for lane: int in IDLE.size():
			r.idle = IDLE[lane]
			r.moving = MOVING[(index + lane) % MOVING.size()]
			r.options = variants[(index + dt + lane) % variants.size()]
			_record(label, r)

func _edges() -> void:
	var minus := PackedByteArray([0, 0, 0, 128]).decode_float(0)
	_check(_vec(Vector3(minus, -1, 0)) != _vec(Vector3(0, -1, 0)), "negative zero preserved")
	var vectors: Array[Vector3] = [
		Vector3.ZERO, Vector3(minus, minus, minus), Vector3(0, -1, 0), Vector3(minus, -1, 0),
		Vector3(1, minus, 0), Vector3(-1, minus, 0), Vector3(minus, 0, 2.5),
		Vector3(1.0e-30, -1.0e-30, 0), Vector3(2.0e-23, -2.0e-23, minus),
		Vector3(-1.0e-18, 3.0e-19, 1.0e-17), Vector3(1.0e-9, -1.0e-8, 1.0e-7),
		Vector3(0.0001, -0.00001, 0.0005), Vector3(-0.01, 0.000001, -0.001),
		Vector3(1.0, -0.00017, 0.00021), Vector3(0.70710677, 0.70710677, -0.01),
		Vector3(3.14, -0.0034, 4.52), Vector3(533.8, 5.192, -0.03), Vector3(1.1e15, -1.3e14, 7.05e12)]
	for i in vectors.size():
		_edge("delta%d" % i, Vector3.RIGHT, vectors[i], i)
	_edge("south plus", Vector3(minus, -1, 0), Vector3(0, -1, 0), 0)
	_edge("south minus", Vector3(0, -1, 0), Vector3(minus, -1, 0), 1)
	_edge("reverse", Vector3(0.6, -0.8, 0), Vector3(-0.6, 0.8, 0.125), 2)
	_edge("turn left", Vector3.RIGHT, Vector3.UP, 0)
	_edge("turn right", Vector3.RIGHT, Vector3.DOWN, 0)
	# With a unit X target the old X component supplies the chosen dot.
	# Probe adjacent f32 values around settle, deadband, small-step cosine
	# and the two normal/run speed knees. Include both sides of the cross.
	for threshold: float in [1.0, 0.99, 0.999758, 0.81666667, 0.48333333, 0.90833333, 0.74166667]:
		for offset: int in [-2, -1, 0, 1, 2]:
			var x := _neighbor(threshold, offset)
			var y := sqrt(maxf(0.0, 1.0 - x * x))
			for sign_y: float in [-1.0, 1.0]:
				_edge("dot", Vector3(x, sign_y * y, 0), Vector3.RIGHT, offset + 2)
	for code in [80, 81, 82, 83]:
		_check(turns.has(code), "turn %d observed" % code)

func _prepare() -> void:
	# Precompute all inputs outside timing. 15 bearings per frame, 64 frames.
	# Mostly straight/nearby headings, a few corners, plus reversing rows.
	# Independent idle and gait arms exercise the public calls directly.
	const OFFSETS := [0.0, 0.0, 0.0, 0.0, 0.0, -0.00001, 0.00008, 0.013, -0.029,
		0.080, -0.141, 0.145, -0.44, 1.17, PI]
	for frame: int in FRAMES:
		for actor: int in COUNT:
			var r := Row.new()
			var k := frame * COUNT + actor
			var bearing := actor * 0.41 + frame * 0.0087
			var goal := bearing + float(OFFSETS[(actor + frame) % COUNT])
			r.old = Vector3(cos(bearing), sin(bearing), 0)
			r.target = Vector3(cos(goal), sin(goal), 0)
			r.delta = r.target * (0.001 + (k % 79) * 0.079)
			if k % 4 == 0: r.delta.z = (actor - 7) * 0.038
			r.dt = DT[frame % DT.size()]
			r.idle = IDLE[k % IDLE.size()]
			r.moving = MOVING[k % MOVING.size()]
			r.options = {"modelType":1, "restored":(actor + frame) % 2}
			rows.append(r)
			_record("row%d" % k, r)
	_check(rows.size() == COUNT * FRAMES, "15 rows per frame")

func _bench() -> void:
	# One call per row per arm. Collect raw batches, excluding two warmups.
	# No setup, iteration over results, digest or logging inside the timed loop.
	for arm: String in ["length32", "normalized32", "facing_step", "facing_orientation_no_request"]:
		var samples := []
		var first: PackedByteArray
		for batch in range(-2, BATCHES):
			var sink := 0.0
			var start := Time.get_ticks_usec()
			match arm:
				"length32":
					for r: Row in rows:
						sink += Motion.length32(r.delta)
				"normalized32":
					for r: Row in rows:
						sink += Motion.normalized32(r.delta).x
				"facing_step":
					for r: Row in rows:
						var step := Motion.facing_step(r.old, r.target, r.idle, r.dt, r.options)
						sink += step.orientation.x
				"facing_orientation_no_request":
					for r: Row in rows:
						sink += Motion.facing_orientation_no_request(r.old, r.target, r.moving, r.dt).x
			var elapsed := Time.get_ticks_usec() - start
			if batch == -2: first = _scalar(sink)
			_check(is_finite(sink) and sink != 0 and first == _scalar(sink), arm + " stable batch")
			if batch >= 0: samples.append(elapsed)
		var sorted := samples.duplicate()
		sorted.sort()
		print("MOTION_FACE_BENCH arm=", arm, " calls_per_batch=", rows.size(),
			" median_us_per_15_rows=", float(sorted[5]) / FRAMES, " samples_us=", samples)

func _initialize() -> void:
	_run.call_deferred()

func _run() -> void:
	_edges()
	_prepare()
	var digest := HashingContext.new()
	digest.start(HashingContext.HASH_SHA256)
	digest.update(var_to_bytes(trace))
	var checksum := digest.finish().hex_encode()
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--expected="):
			_check(arg.trim_prefix("--expected=") == checksum, "baseline bitwise motion trace")
	if failures.is_empty() and OS.get_cmdline_user_args().has("--motion-bench"): _bench()
	print("MOTION_FACE_CHECK checks=", checks, " cases=", trace.size(), " sha256=", checksum, " failures=", failures)
	quit(0 if failures.is_empty() else 1)
