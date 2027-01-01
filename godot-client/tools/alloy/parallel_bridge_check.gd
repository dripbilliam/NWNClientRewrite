extends SceneTree
# Compare the worker path with the serial decoder, including its sticky errors.
const Frames := preload("res://systems/bridge_frames.gd")
var checks := 0
var failures := 0

func check(value: bool, label: String) -> void:
	checks += 1
	if not value:
		failures += 1
		push_error(label)

func line(bytes: int, kind: String = "notice") -> PackedByteArray:
	var message := {"kind":kind,"text":"Łöwe🍎"}
	message.text += "x".repeat(bytes - JSON.stringify(message).to_utf8_buffer().size())
	return (JSON.stringify(message) + "\n").to_utf8_buffer()

func stream() -> PackedByteArray:
	var metadata := {"kind":"particle-stream","connection":1,"areaId":2147483649,
			"generation":2,"transferId":3,"epoch":4,"sequence":5,"emitters":[]}
	var body := JSON.stringify(metadata).to_utf8_buffer()
	var bytes := PackedByteArray([0x89,0x50,0x41,0x52,0,0,0,0,0,0,0,0])
	bytes.encode_u32(4, 4 + body.size())
	bytes.encode_u32(8, body.size())
	bytes.append_array(body)
	return bytes

func compare(parts: Array, reject: bool = false) -> void:
	var serial := Frames.new()
	var paired := Frames.new()
	for bytes in parts:
		var original: PackedByteArray = bytes.duplicate()
		var expected := serial.feed(bytes, false)
		var received := paired.feed(bytes, true)
		check(bytes == original, "Decoder changed caller bytes")
		check(var_to_bytes(received) == var_to_bytes(expected), "Message data and order")
		check(paired.last_frame_sizes == serial.last_frame_sizes, "Wire accounting")
		check(paired.pending == serial.pending and paired.failure == serial.failure, "Retained suffix and failure")
	check(paired.pending.is_empty() and paired.failure.is_empty() != reject, "Final decoder state")
	if reject:
		var failure := paired.failure
		check(paired.last_frame_sizes.is_empty() and paired.feed(line(64)).is_empty() \
				and paired.failure == failure and paired.pending.is_empty(), "Sticky failure")

# Use known frame boundaries as an independent oracle. Both decoders share
# the input storage policy, so comparing them alone cannot expose aliasing.
func mixed_burst() -> void:
	var scope := {"connection":1, "generation":2, "serial":21}
	var before := {"kind":"movement", "connection":1, "generation":2, "areaId":7,
			"records":[{"id":3, "clientKnownLifetime":1, "revision":8, "changes":{"animation":0}, "initial":{}}]}
	var after := before.duplicate(true)
	after.records[0].revision = 9
	var header := scope.merged({"kind":"raw-world-begin", "count":1, "data":{"bridgeMode":"delta",
			"bridgeBaseSerial":20, "controlledId":3, "area":{"id":7, "name":"x".repeat(5000)}}})
	var chunk := scope.merged({"kind":"raw-world-chunk", "objects":[{"id":3, "rawMotionRevision":8,
			"objectType":5, "clientKnownLifetime":1, "name":"Łöwe🍎".repeat(1000)}]})
	var wire := PackedByteArray()
	var sizes := PackedInt32Array()
	var expected := []
	for row in [before, header, chunk, scope.merged({"kind":"raw-world-end"}), after]:
		var text := JSON.stringify(row)
		var line_bytes := (text + "\n").to_utf8_buffer()
		wire.append_array(line_bytes)
		sizes.append(line_bytes.size())
		expected.append(JSON.parse_string(text))
	var binary_start := wire.size()
	var binary := stream()
	wire.append_array(binary)
	sizes.append(binary.size())
	var particle: Dictionary = JSON.parse_string(binary.slice(12).get_string_from_utf8())
	particle["streams"] = []
	expected.append(particle)
	var chunk_start := sizes[0] + sizes[1]
	for paired in [false, true]:
		for cuts in [[wire.size()], [1, 3, sizes[0] + 8, wire.size()],
				[chunk_start + 9, binary_start + 3, binary_start + 9, wire.size()],
				[binary_start, binary_start + 1, wire.size() - 1, wire.size()]]:
			var reader := Frames.new()
			var start := 0
			var consumed := 0
			var index := 0
			for stop in cuts:
				var input := wire.slice(start, stop)
				var delivered := reader.feed(input, paired)
				input.fill(0xff)
				input.clear()
				var first := index
				while index < sizes.size() and consumed + sizes[index] <= stop:
					consumed += sizes[index]
					index += 1
				check(reader.failure.is_empty() and var_to_bytes(delivered) == var_to_bytes(expected.slice(first, index)),
						"Mixed burst data and order after buffer reuse")
				check(reader.last_frame_sizes == sizes.slice(first, index), "Mixed burst exact byte counts")
				check(reader.pending == wire.slice(consumed, stop), "Private partial frame after buffer reuse")
				start = stop

func _initialize() -> void:
	call_deferred("run")

func run() -> void:
	mixed_burst()
	var chunk := line(8000, "raw-world-chunk")
	var header := line(7000, "raw-world-begin")
	var end := line(64, "raw-world-end")
	var wire := header + chunk + end
	for a in [4095, 4096, 4097]:
		for b in [4095, 4096, 4097]:
			compare([line(a) + line(b) + end])
	for bytes in [wire, wire + wire, wire + stream() + wire, header + stream() + chunk + end, stream() + wire]:
		compare([bytes])
		for offset in [1, header.size() - 1, header.size(), header.size() + 151, bytes.size() - 3]:
			compare([bytes.slice(0, offset), bytes.slice(offset)])
	var small := line(180, "raw-world-begin")
	var split := small + chunk + chunk + end
	compare([split])
	for offset in [small.size(), small.size() + 300, small.size() + chunk.size() + 300, split.size() - 1]:
		compare([split.slice(0, offset), split.slice(offset)])
	for offset in range(1, 64):
		compare([header.slice(0, offset), header.slice(offset) + chunk])
	var reserved := line(5000, "particle-stream")
	var invalid := ("[\"" + "x".repeat(5000) + "\"]\n").to_utf8_buffer()
	for bytes in [header + invalid, reserved + header, invalid + reserved, wire + invalid,
			header + line(Frames.MAX_JSON + 1), header + "x".repeat(Frames.MAX_JSON + 1).to_utf8_buffer()]:
		compare([bytes], true)
	compare([header.slice(0, 3), header.slice(3) + invalid], true)
	compare([PackedByteArray([0x89,0,0,0,0,0,0,0])], true)
	print("Parallel bridge checks=", checks, " failures=", failures)
	quit(0 if failures == 0 else 1)
