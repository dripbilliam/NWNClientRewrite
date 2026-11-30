extends SceneTree

const ClipCache = preload("res://systems/native_render/clip_key_cache.gd")
const PackedKeys = preload("res://systems/native_data/packed_animation_keys.gd")

var checks := 0
var failures: Array[String] = []

func _initialize() -> void:
	call_deferred("run")

func expect(condition: bool, label: String) -> void:
	checks += 1
	if not condition:
		failures.append(label)

func exact_keys(channel: Dictionary, label: String) -> Array:
	var keys := ClipCache.keys(channel)
	expect(var_to_bytes(keys) == var_to_bytes(PackedKeys.keys(channel)), label)
	return keys

func verify_transform_template(channel: Dictionary) -> void:
	var first := Animation.new()
	var second := Animation.new()
	ClipCache.append_transform(first, ^"PartA", Animation.TYPE_POSITION_3D, channel)
	var entries_after_first := ClipCache.entries.size()
	ClipCache.append_transform(second, ^"PartB", Animation.TYPE_POSITION_3D, channel)
	expect(ClipCache.entries.size() == entries_after_first, "The same source reuses a template across different bindings")
	expect(first.track_get_path(0) == ^"PartA" and second.track_get_path(0) == ^"PartB", "Both animations retain their own target path")
	var exact := true
	var reference := PackedKeys.keys(channel)
	for index in reference.size():
		var value: Array = reference[index].value
		exact = exact and second.track_get_key_time(0, index) == reference[index].time and second.track_get_key_value(0, index) == Vector3(value[0], value[1], value[2])
	expect(exact, "Copied native tracks preserve exact key times and transform values")
	var original: Variant = second.track_get_key_value(0, 0)
	first.track_set_key_value(0, 0, Vector3(3.0, 4.0, 5.0))
	first.loop_mode = Animation.LOOP_LINEAR
	expect(second.track_get_key_value(0, 0) == original and second.loop_mode == Animation.LOOP_NONE, "Key edits and loop settings remain private to each animation")
	first = null
	var after_retirement := Animation.new()
	ClipCache.append_transform(after_retirement, ^"PartC", Animation.TYPE_POSITION_3D, channel)
	expect(after_retirement.track_get_path(0) == ^"PartC" and after_retirement.track_get_key_value(0, 0) == original, "Copied tracks and retirement cannot mutate reusable source data")

func run() -> void:
	var binary := {"source_property": "position", "property": "position", "native_keys": {
		"values": PackedFloat32Array([0.0, 0.5, 1.0, 2, 3, 4, 5, 6, 7, 8, 9, 10]),
		"times": 0, "first": 3, "rows": 3, "components": 3, "bezier": false,
	}}
	var first := exact_keys(binary, "Binary position keys retain their exact values and times")
	verify_transform_template(binary)
	var second := binary.duplicate(true)
	var shifted_values: PackedFloat32Array = second.native_keys.values
	shifted_values.insert(0, 99.0)
	second.native_keys.values = shifted_values
	second.native_keys.times = 1
	second.native_keys.first = 4
	expect(is_same(first, exact_keys(second, "Separate binary pools normalize identically")), "Matching active slices share normalized storage regardless of pool or offsets")
	second.position_scale = 0.75
	expect(not is_same(first, exact_keys(second, "Inheritance scale is applied exactly")), "Different inherited position scales cannot reuse an entry")
	second.position_scale = 1.0
	second.native_keys.time_values = PackedFloat64Array([0.0, 0.500000001, 1.0])
	expect(not is_same(first, exact_keys(second, "Sub-float time differences are retained")), "Different double-precision times cannot reuse an entry")
	var rotation := {"source_property": "orientation", "property": "quaternion", "native_keys": {
		"values": PackedFloat64Array([0.0, 1.0, 0.0, 0.1, 0.0, 1.0, 0.0, 0.25, 0.0, 1.0, 0.0, 0.5]),
		"time_values": PackedFloat64Array([0.0, 0.3, 1.0]),
		"first": 0, "rows": 3, "components": 4, "bezier": false, "ascii_axis_angle": true,
	}}
	var axis_angle := exact_keys(rotation, "ASCII axis-angle normalization stays exact")
	rotation.native_keys.ascii_axis_angle = false
	var normalized := exact_keys(rotation, "Binary quaternion normalization stays exact")
	rotation.native_keys.axis_angle_converted = true
	var converted := exact_keys(rotation, "Original converted-quaternion route stays exact")
	expect(not is_same(axis_angle, normalized) and not is_same(normalized, converted), "Quaternion decoding modes do not share cached results")
	var bezier := binary.duplicate(true)
	bezier.native_keys.values = PackedFloat32Array(range(30))
	bezier.native_keys.bezier = true
	var curve := exact_keys(bezier, "Bezier values and handles stay exact")
	bezier.native_keys.values[11] = -100.0
	expect(not is_same(curve, exact_keys(bezier, "A changed Bezier tangent stays exact")), "Different tangents cannot reuse an entry")
	for index in ClipCache.MAX_RESIDENT_ROWS / 3 + 5:
		binary.native_keys.values[3] = float(index + 100)
		ClipCache.keys(binary)
	expect(ClipCache.resident_rows <= ClipCache.MAX_RESIDENT_ROWS and ClipCache.entries.size() == ClipCache.order.size(), "Cache row budget holds through FIFO rotation")
	expect(is_same(ClipCache.keys(binary), ClipCache.keys(binary)), "Current normalized data remains reusable after eviction")
	print(JSON.stringify({"passed": failures.is_empty(), "checks": checks, "failures": failures}))
	quit(0 if failures.is_empty() else 1)
