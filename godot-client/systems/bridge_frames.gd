extends RefCounted

const WorkLog=preload("res://tools/alloy/work_trace.gd")
const MAX_JSON := 1048576
const MAX_BINARY := 8388608
const PARALLEL_BYTES := 4096

# A worker only owns a complete, detached line. No scene, network or session
# objects are accessed, and the feed always joins before validating either line.
class JsonLine:
	var bytes: PackedByteArray
	var value: Variant
	func decode() -> void:
		value = JSON.parse_string(bytes.get_string_from_utf8())

var pending := PackedByteArray()
var failure := ""
# Private accounting beside feed's unchanged message API; never trust a size
# supplied inside a decoded message when retaining an ordered admission backlog.
var last_frame_sizes:=PackedInt32Array()

func reject(reason: String) -> Array:
	failure = reason
	pending.clear()
	last_frame_sizes.clear()
	return []

func feed(bytes: PackedByteArray, allow_pair: bool = true) -> Array:
	last_frame_sizes.clear()
	if not failure.is_empty():
		return []
	# Borrow this read only for the synchronous scan. A previous fragment
	# already belongs to the decoder and needs the incoming bytes appended.
	var batch := bytes
	if WorkLog.active:
		WorkLog.event("bridge.input", -1, -1, -1, -1, "", "bridge_frames.feed",
				"borrowed" if pending.is_empty() else "appended", bytes.size())
	if not pending.is_empty():
		pending.append_array(bytes)
		batch = pending
	var frames: Array = []
	# Consume a batch by offset. Repeatedly slicing the unread suffix copied it
	# once per message during raw-world bursts, although parsing never mutates it.
	var cursor:=0
	var decoded_end := -1
	var decoded_next: Variant
	while cursor<batch.size():
		if batch[cursor] == 0x89:
			if batch.size()-cursor < 8:
				break
			if batch[cursor+1] != 0x50 or batch[cursor+2] != 0x41 or batch[cursor+3] != 0x52:
				return reject("Invalid binary bridge magic")
			var length := int(batch.decode_u32(cursor+4))
			if length < 4 or length > MAX_BINARY:
				return reject("Oversized binary bridge frame")
			if batch.size()-cursor < 8 + length:
				break
			var payload := batch.slice(cursor+8, cursor+8+length)
			cursor+=8+length
			var size := int(payload.decode_u32(0))
			if size < 2 or size > 65536 or size + 4 > payload.size():
				return reject("Invalid binary metadata length")
			var metadata: Variant = JSON.parse_string(payload.slice(4, 4 + size).get_string_from_utf8())
			if not metadata is Dictionary or metadata.get("kind") != "particle-stream" or not metadata.get("emitters") is Array or metadata.emitters.size() > 128:
				return reject("Invalid binary particle metadata")
			for key in ["connection", "areaId", "generation", "transferId", "epoch", "sequence"]:
				if not _integer(metadata.get(key)):
					return reject("Invalid binary particle scope")
			var offset := size + 4
			var streams: Array = []
			var ids := {}
			for row in metadata.emitters:
				if not row is Dictionary or not _integer(row.get("id")) or ids.has(int(row.id)) or not _integer(row.get("count")) or not _integer(row.get("capacity")):
					return reject("Invalid particle stream identity/count")
				ids[int(row.id)] = true
				var count := int(row.count)
				var capacity := int(row.capacity)
				if capacity > 196608 or count > capacity or count % 6 != 0 or capacity % 6 != 0 or not _integer(row.get("positionBytes")) or not _integer(row.get("attributeBytes")) or int(row.positionBytes) != capacity * 12 or int(row.attributeBytes) != capacity * 12 or offset + capacity * 24 > payload.size():
					return reject("Invalid particle stream boundaries")
				if count > 0 and not _bounds(row.get("bounds")):
					return reject("Invalid particle bounds")
				streams.append({"row": row, "positions": payload.slice(offset, offset + capacity * 12), "attributes": payload.slice(offset + capacity * 12, offset + capacity * 24)})
				offset += capacity * 24
			if offset != payload.size():
				return reject("Trailing particle stream bytes")
			metadata["streams"] = streams
			frames.append(metadata)
			last_frame_sizes.append(8+length)
		else:
			var end := decoded_end if decoded_end >= 0 else batch.find(10,cursor)
			if end < 0:
				if batch.size()-cursor > MAX_JSON:
					return reject("Oversized partial JSON bridge frame")
				break
			if end-cursor > MAX_JSON:
				return reject("Oversized JSON bridge frame")
			var value: Variant
			if decoded_end >= 0:
				value = decoded_next
				decoded_next = null
				decoded_end = -1
			else:
				# Raw world headers and object chunks usually arrive in the same
				# read. Overlap their parses without queuing another frame.
				var next := end + 1
				if allow_pair and end-cursor >= PARALLEL_BYTES and batch.size()-next > PARALLEL_BYTES \
						and batch[next] != 0x89 and OS.get_thread_caller_id() == OS.get_main_thread_id():
					var limit := batch.find(10, next)
					if limit-next >= PARALLEL_BYTES and limit-next <= MAX_JSON:
						decoded_end = limit
				if decoded_end >= 0:
					allow_pair = false
					var first := JsonLine.new()
					first.bytes = batch.slice(cursor, end)
					var launch := WorkLog.begin("job.json.submit", -1, -1, -1, -1, "", "bridge_frames.feed") if WorkLog.active else 0
					var task := WorkerThreadPool.add_task(first.decode, true, "World header JSON")
					if launch: WorkLog.end(launch, "queued" if task >= 0 else "fallback", first.bytes.size())
					decoded_next = JSON.parse_string(batch.slice(next, decoded_end).get_string_from_utf8())
					var join := WorkLog.begin("job.json.join", -1, -1, -1, -1, "", "bridge_frames.feed", launch) if launch else 0
					var ok := true
					if task < 0:
						first.decode()
					else:
						ok = WorkerThreadPool.wait_for_task_completion(task) == OK
					if join: WorkLog.end(join, "complete" if ok else "failed")
					if not ok:
						return reject("Could not decode parallel bridge frame")
					value = first.value
				else:
					value = JSON.parse_string(batch.slice(cursor, end).get_string_from_utf8())
			if not value is Dictionary:
				return reject("Invalid JSON bridge frame")
			if value.get("kind") == "particle-stream":
				return reject("Particle streams require binary framing")
			frames.append(value)
			last_frame_sizes.append(end-cursor+1)
			cursor=end+1
	# The caller can reuse its buffer immediately, even when the first
	# frame was incomplete. Keep an already owned partial in place.
	if cursor < batch.size():
		if cursor > 0 or pending.is_empty():
			pending = batch.slice(cursor)
			if WorkLog.active: WorkLog.event("bridge.input", -1, -1, -1, -1, "", "bridge_frames.feed", "retained", pending.size())
	elif not pending.is_empty():
		pending = PackedByteArray()
	return frames

func _integer(value: Variant) -> bool:
	return (value is int or value is float) and is_finite(float(value)) and float(value) >= 0 and float(value) <= 9007199254740991.0 and float(value) == floor(float(value))

func _bounds(value: Variant) -> bool:
	if not value is Dictionary:
		return false
	for key in ["min", "max"]:
		if not value.get(key) is Array or value[key].size() != 3:
			return false
		for scalar in value[key]:
			if not (scalar is float or scalar is int) or not is_finite(float(scalar)):
				return false
	return value.max[0] >= value.min[0] and value.max[1] >= value.min[1] and value.max[2] >= value.min[2]
