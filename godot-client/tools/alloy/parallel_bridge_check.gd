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
		var expected := serial.feed(bytes, false)
		var received := paired.feed(bytes, true)
		check(var_to_bytes(received) == var_to_bytes(expected), "Message data and order")
		check(paired.last_frame_sizes == serial.last_frame_sizes, "Wire accounting")
		check(paired.pending == serial.pending and paired.failure == serial.failure, "Retained suffix and failure")
	check(paired.pending.is_empty() and paired.failure.is_empty() != reject, "Final decoder state")
	if reject:
		check(paired.last_frame_sizes.is_empty() and paired.feed(line(64)).is_empty(), "Sticky failure")

func _initialize() -> void:
	call_deferred("run")

func run() -> void:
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
	print("Parallel bridge checks=", checks, " failures=", failures)
	quit(0 if failures == 0 else 1)
