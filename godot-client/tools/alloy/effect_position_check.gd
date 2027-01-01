extends SceneTree

# Exercise the physical list and the actual clock and audio owners with no
# renderer or sound files. Each blank duration still has its own voice.
const Fixture := preload("res://tools/alloy/retained_duration_check.gd")
const Recorder := preload("res://tools/alloy/work_trace.gd")
const ACTORS := 32
const VOICES := 4
const TICKS := 8

class AudioHost extends RefCounted:
	var pivots := {}
	var controlled_id := 0
	var world_scope := {"ticket":1}
	var requests := []
	var on_first: Callable

	func command(value: Dictionary) -> void:
		if value.kind != "world-audio-resource": return
		requests.append(value.name)
		if value.name == "first": on_first.call()

class CustomAudio extends "res://systems/native_render/effect_audio.gd":
	var calls := []

	func _tick(row: Dictionary) -> void:
		calls.append(row.id)

func _initialize() -> void:
	_run.call_deferred()

func _run() -> void:
	var ok := run_counts(root, Callable()) and _audio_lifetime()
	if ok: print("Effect position checks passed")
	else: printerr("Effect position or audio lifetime check failed")
	quit(0 if ok else 1)

static func _due(audio, resource: String) -> int:
	var id: int = audio.one_shot(resource, null, 0.0, 8, 1)
	audio.voices[id].delayStart = (Time.get_ticks_msec() - 100) & 0xffffffff
	return id

static func _mixed(audio, host: AudioHost) -> bool:
	var quiet: int = audio.create_sound("", 1)
	var first := _due(audio, "first")
	var changed: int = audio.create_sound("", 2)
	var dropped := _due(audio, "dropped")
	var last := _due(audio, "last")
	audio.play(quiet)
	if audio._blank_effects != 2 or audio.voices[quiet].requested: return false
	# No resource is delivered. The first request starts a later retained
	# voice, withdraws another, then adds a due voice outside this snapshot.
	host.on_first = func():
		audio.voices[changed].name = "changed"
		audio.play(changed)
		audio.destroy(dropped)
		_due(audio, "added")
	audio.advance()
	host.on_first = Callable()
	if host.requests != ["first", "changed", "last"] or audio._blank_effects != 1 \
			or audio.voices.has(dropped) or not audio.voices[changed].requested: return false
	audio.advance()
	if host.requests != ["first", "changed", "last", "added"]: return false
	for id in [first, changed, last, audio.serial]: audio.destroy(id)
	audio.stop(quiet)
	audio.advance()
	return audio.voices.keys() == [quiet] and audio._blank_effects == 1 \
			and audio.voices[quiet].stage == "stopped" and audio.stats.retired == 5

func _audio_lifetime() -> bool:
	var host := AudioHost.new()
	var audio := Fixture.Audio.new()
	root.add_child(audio)
	audio.configure(host)
	var ok := _mixed(audio, host)
	audio.close()
	ok = ok and audio._blank_effects == 0 and audio.voices.is_empty()
	audio.free()
	# A substitute tick may observe even the never-played handles.
	var custom := CustomAudio.new()
	root.add_child(custom)
	custom.configure(host)
	var id := custom.create_sound("", 3)
	custom.advance()
	ok = ok and custom.calls == [id]
	custom.close()
	custom.free()
	return ok

static func _fixture(tree_root: Node, actors: int, interleaved: bool):
	var fx = Fixture.duration_fixture(tree_root, true, func(_id, _pivot, _rgb, _world): return false, false)
	var world = fx.world
	# Three model-only phases and one passive Type 3 duration per actor.
	fx.tables.progfx.orderedRows[0].Type = "3"
	world.position = Vector3(0.5, 1.25, 2.0)
	for id in range(1, actors + 1):
		if id != 1:
			var pivot := Node3D.new()
			world.add_child(pivot)
			world.instances[id] = pivot
		world.instances[id].position = Vector3(id + 0.25, 1.0, -2.0)
		world.desired[id] = {"key":"actor", "object":{"id":id, "objectType":5,
				"nativeLifetime":id, "clientKnownLifetime":1, "appearance":{"appearance":0}}}
		world.installed[id] = "actor"
	for n in actors * VOICES:
		var id: int = 1 + (n % actors if interleaved else floori(n / float(VOICES)))
		var visual: int = floori(n / float(actors)) if interleaved else n % VOICES
		fx.reserve(id, id, {"visualId":visual, "sourceId":0x7f000000}, false)
	# Leave the normal two starts per step in force. Fractional start times
	# must survive even when two clocks use identical coordinates.
	for i in actors * 2 + 4: fx.advance(0.016 + float(i % 3) * 0.00011)
	return fx

static func _capture(fx, actors: int) -> Array:
	var count := actors * VOICES
	if fx.stats.started != count or fx.entries.size() != count or not fx._records_settled() \
			or fx.world_audio.voices.size() != count: return []
	var rows := []
	var ages := {}
	for id in range(1, count + 1):
		var entry: Dictionary = fx.entries[id]
		var live = entry.runtime
		if live == null or live.state.sound118 != id: return []
		var programmed: bool = entry.visual == 2
		if live.state.programPhaseFa != (2 if programmed else 0) or live._duration_type != (3 if programmed else 0):
			return []
		var voice: Dictionary = fx.world_audio.voices[id]
		if voice.effectId != id or not voice.name.is_empty(): return []
		rows.append({"id":id, "actor":entry.actor, "runtime":live, "frames":live.clock.frames,
				"age":live.clock.elapsed_ms, "xyz":voice.position})
		ages[live.clock.elapsed_ms] = true
	if ages.size() != actors * 2: return []
	# Same-owner voices may use the same input but each owns its buffer.
	_poison(rows)
	for row in rows:
		if row.xyz[0] != -float(row.id): return []
	return rows

static func _poison(rows: Array) -> void:
	# A stationary actor must also overwrite all three components in place.
	for row in rows:
		row.xyz[0] = -float(row.id)
		row.xyz[1] = -500.0
		row.xyz[2] = -600.0

static func _check_step(fx, row: Dictionary, delta: float, point: Vector3) -> bool:
	var live = row.runtime
	var voice: Dictionary = fx.world_audio.voices.get(row.id, {})
	if not is_instance_valid(live) or not is_same(fx.entries.get(row.id, {}).get("runtime"), live) \
			or live.state.sound118 != row.id or not is_same(voice.get("position"), row.xyz): return false
	row.frames += 1
	row.age += delta * 1000.0
	# Compare the rounded NWN axes, including the sign of the zero Z input.
	var expected := Color(point.x, -point.z, point.y)
	return live.clock.frames == row.frames and live.clock.elapsed_ms == row.age \
			and live.clock.previous_ms == floorf(row.age) \
			and var_to_bytes(row.xyz) == var_to_bytes([expected.r, expected.g, expected.b + 0.0])

static func _ticks(fx, rows: Array, moving: int) -> bool:
	for tick in TICKS:
		for actor in range(1, moving + 1):
			fx.world.instances[actor].position = Vector3(actor + 0.25, 1.0 + (tick + 1) / 11.0, -3.0 - tick)
		_poison(rows)
		var delta := 1.0 / 60.0 if tick % 2 == 0 else 0.01225
		fx.advance(delta)
		fx.world_audio.advance()
		for row in rows:
			if not _check_step(fx, row, delta, fx.world.instances[row.actor].global_position):
				printerr("Unexpected position or clock at step ", tick, " voice ", row.id)
				return false
	return true

static func _writer(fx, rows: Array, alias: bool) -> bool:
	var pivot: Node3D = fx.world.instances[1]
	var audio = fx.world_audio
	var original: Callable = audio.visual_clock_writer
	var first := pivot.global_position
	var shift := Vector3(0.5, 1.0, -2.0)
	var calls := []
	var writer := func(id: int, point: Vector3):
		calls.append(id)
		audio.move_visual_clock(id, point)
		pivot.position += shift
	# Matching a mutable alias does not make a custom writer callback-free.
	# Also split a normal run after the first voice with just one replacement.
	if alias: audio.visual_clock_writer = writer
	for row in rows:
		if alias or row.id == 2: row.runtime.phase.clock_sound_position = writer
	_poison(rows)
	fx.advance(0.00725)
	audio.advance()
	audio.visual_clock_writer = original
	for row in rows: row.runtime.phase.clock_sound_position = original
	if calls != ([1, 2, 3, 4] if alias else [2]): return false
	for row in rows:
		var moves: int = row.id - 1 if alias else int(row.id > 2)
		if not _check_step(fx, row, 0.00725, first + shift * moves): return false
	return true

static func run_counts(tree_root: Node, stage: Callable) -> bool:
	for label in ["position-grouped", "position-interleaved", "position-moving", "position-writer"]:
		var custom: bool = label == "position-writer"
		var actors := 1 if custom else ACTORS
		var fx = _fixture(tree_root, actors, label == "position-interleaved")
		var rows := _capture(fx, actors)
		var token: int = stage.call(label) if stage.is_valid() else 0
		var ok := rows.size() == actors * VOICES
		if ok:
			ok = _writer(fx, rows, true) if custom else _ticks(fx, rows, ACTORS if label == "position-moving" else 16)
		Recorder.end(token, "checked" if ok else "failed")
		if ok and custom: ok = _writer(fx, rows, false)
		var world: Node = fx.world
		fx.close()
		world.free()
		if not ok:
			printerr("Effect position check failed at ", label)
			return false
	return true
