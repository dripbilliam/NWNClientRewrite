extends RefCounted

const ANALYSIS_RATE := 44100
const BLOCK_SIZE := 2205
const BLOCK_COUNT := 12
const MAX_SOURCE_BYTES := 64 * 1024 * 1024
const CONCURRENT_ANALYSES := 2
const SILENCE_DB := -120.0
const LOUDNESS_META := &"_nwn_area_loudness_db"
const PEAK_META := &"_nwn_area_loudness_peak"
const PENDING_META := &"_nwn_area_loudness_pending"
const QUEUE_NAME := &"AreaTrackLoudness"

class Cancellation extends RefCounted:
	var _lock := Mutex.new()
	var _cancelled := false

	func cancel() -> void:
		_lock.lock()
		_cancelled = true
		_lock.unlock()

	func cancelled() -> bool:
		_lock.lock()
		var stopped := _cancelled
		_lock.unlock()
		return stopped

class Queue extends Node:
	var tasks: Dictionary = {}

	func measure(stream: AudioStream, analysis: Callable, mix_rate: float, updated: Signal) -> void:
		var key := stream.get_instance_id()
		var cancellation := Cancellation.new()
		var publish := _publish.bind(key)
		stream.set_meta(PENDING_META, true)
		var thread := WorkerThreadPool.add_task(func() -> void:
			var result: Vector2 = analysis.call(cancellation)
			if not cancellation.cancelled(): publish.call_deferred(result), false, "Area track loudness")
		tasks[key] = {"stream":stream, "thread":thread, "cancellation":cancellation, "mix_rate":mix_rate, "updated":updated}

	func _publish(result: Vector2, key: int) -> void:
		if not tasks.has(key): return
		var job: Dictionary = tasks[key]
		tasks.erase(key)
		WorkerThreadPool.wait_for_task_completion(job.thread)
		var stream: AudioStream = job.stream
		stream.remove_meta(PENDING_META)
		# A live voice can retry after a device change using the new mixer rate.
		if AudioServer.get_mix_rate() == job.mix_rate:
			stream.set_meta(LOUDNESS_META, result.x)
			stream.set_meta(PEAK_META, result.y)
		job.updated.emit()

	func _exit_tree() -> void:
		for job in tasks.values(): job.cancellation.cancel()
		for job in tasks.values():
			WorkerThreadPool.wait_for_task_completion(job.thread)
			job.stream.remove_meta(PENDING_META)
		tasks.clear()

static func gain_for(stream: AudioStream, ambience: bool, updated: Signal, context: Node) -> float:
	if stream == null: return 1.0
	if stream.has_meta(LOUDNESS_META):
		var target := -30.0 if ambience else -22.0
		return db_to_linear(correction_db(float(stream.get_meta(LOUDNESS_META)), target, float(stream.get_meta(PEAK_META, 1.0))))
	if stream.has_meta(PENDING_META) or not context.is_inside_tree(): return 1.0
	var root := context.get_tree().root
	var queue := root.get_node_or_null(NodePath(QUEUE_NAME)) as Queue
	if queue != null and queue.tasks.size() >= CONCURRENT_ANALYSES: return 1.0
	var duration := stream.get_length()
	var mix_rate := AudioServer.get_mix_rate()
	var data := _capture(stream) if is_finite(duration) and duration > 0.0 and duration <= 600.0 and mix_rate > 0.0 else {}
	if data.is_empty():
		stream.set_meta(LOUDNESS_META, SILENCE_DB)
		return 1.0
	if queue == null:
		queue = Queue.new()
		queue.name = QUEUE_NAME
		root.add_child(queue, false, Node.INTERNAL_MODE_BACK)
	queue.measure(stream, _measure.bind(data, duration, mix_rate), mix_rate, updated)
	return 1.0

static func correction_db(loudness: float, target: float, peak: float = 0.0) -> float:
	if not is_finite(loudness) or loudness <= -100.0: return 0.0
	var correction := clampf((target - loudness) * 0.5, -12.0, 12.0)
	# Keep at least 1 dB of peak headroom when applying any positive gain.
	if correction > 0.0 and peak > 0.0:
		correction = minf(correction, maxf(0.0, -1.0 - linear_to_db(peak)))
	return correction

static func _capture(stream: AudioStream) -> Dictionary:
	var packet := {}
	if stream is AudioStreamWAV:
		packet = {"pcm":true, "data":stream.data, "format":stream.format, "rate":stream.mix_rate, "stereo":stream.stereo}
	elif stream is AudioStreamMP3:
		packet = {"pcm":false, "data":stream.data}
	if not packet.is_empty() and (packet.data.is_empty() or packet.data.size() > MAX_SOURCE_BYTES):
		return {}
	return packet

static func _measure(cancellation: Cancellation, packet: Dictionary, duration: float, mix_rate: float) -> Vector2:
	if cancellation.cancelled(): return Vector2(SILENCE_DB, 1.0)
	var stream: AudioStream
	if packet.pcm:
		var wave := AudioStreamWAV.new()
		wave.format = packet.format
		wave.mix_rate = packet.rate
		wave.stereo = packet.stereo
		wave.data = packet.data
		stream = wave
	else:
		var mp3 := AudioStreamMP3.new()
		mp3.data = packet.data
		stream = mp3
	var playback := stream.instantiate_playback()
	if playback == null: return Vector2(SILENCE_DB, 1.0)

	var total := maxi(1, roundi(duration * ANALYSIS_RATE))
	var full := total <= BLOCK_COUNT * BLOCK_SIZE
	# Decode short clips in full; sample twelve 50 ms blocks across longer
	# tracks. Long tracks may attenuate but do not boost an unknown true peak.
	var count := mini(BLOCK_COUNT, ceili(float(total) / BLOCK_SIZE))
	var rate_scale := mix_rate / float(ANALYSIS_RATE)
	var peak := 0.0 if full else 1.0
	var max_energy := 0.0
	var energies := PackedFloat64Array()
	if full: playback.start()
	for block in count:
		if cancellation.cancelled(): break
		if not full:
			var offset := float(total - BLOCK_SIZE) * float(block) / (BLOCK_COUNT - 1)
			playback.start(offset / ANALYSIS_RATE)
		var values := playback.mix_audio(rate_scale, mini(BLOCK_SIZE, total - block * BLOCK_SIZE) if full else BLOCK_SIZE)
		if values.is_empty(): break
		var energy := 0.0
		for sample in values:
			if not sample.is_finite():
				playback.stop()
				return Vector2(SILENCE_DB, 1.0)
			peak = maxf(peak, maxf(absf(sample.x), absf(sample.y)))
			var mono := (sample.x + sample.y) * 0.5
			energy += mono * mono
		energy /= values.size()
		max_energy = maxf(max_energy, energy)
		energies.append(energy)
	playback.stop()
	if energies.size() != count or max_energy <= 0.0: return Vector2(SILENCE_DB, 1.0)

	var sum := 0.0
	var kept := 0
	var gate := max_energy * 0.001
	for energy in energies:
		if energy >= gate:
			sum += energy
			kept += 1
	return Vector2(linear_to_db(sqrt(sum / kept)), peak)
