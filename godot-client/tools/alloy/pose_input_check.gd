extends SceneTree

# Check request data and provider order, including the last step and live substitutions.
const Gait := preload("res://systems/native_data/stock_gait_presentation.gd")
const ID := 761

class Probe extends "res://systems/model_rigs.gd":
	var calls := []
	var current_length := 0.75
	var retained := 0.16

	func primary_clip_length(id: int, animation: int) -> float:
		calls.append(["length",id,animation])
		return current_length if animation == 2 else 1.18

	func retained_animation_time(id: int, animation: int) -> float:
		calls.append(["time",id,animation])
		return retained

func _initialize() -> void:
	var rig := Probe.new()
	var row := {"active":true, "path":[Vector3.RIGHT], "walkDistance":0.9, "runDistance":1.3,
		"scale":0.75, "scale2":1.2, "animation":2, "gait":{"animation":2, "source_animation":2,
		"secondary_animation":2, "rate":1000, "acceleration":1.0, "script":0, "factor":0.67}}
	var trace := HashingContext.new()
	trace.start(HashingContext.HASH_SHA256)
	var checked := 0
	for step in [[2,1000,1.0,0], [4,1000,0.25,0], [4,1200,0.75,0], [4,2200,1.0,0],
			[4,1000,0.25,1], [3,900,0.5,1], [78,1250,1.0,0], [85,950,1.0,0],
			[3,1150,1.0,0,4], [3,1100,0.75,1,2]]:
		row.animation = step[0]
		row.gait.animation = step[0]
		row.gait.source_animation = step[4] if step.size() > 4 else step[0]
		row.gait.rate = step[1]
		row.gait.acceleration = step[2]
		row.gait.script = step[3]
		for variant in [[true,false,0.71,0.25], [true,false,1.23,0.0], [false,true,0.0,0.24], [false,false,0.9,0.13]]:
			row.active = variant[0]
			row.finished = variant[1]
			rig.current_length = variant[2]
			rig.retained = variant[3]
			rig.calls.clear()
			var expected := Gait.request(row,
				func(code: int) -> float: return rig.primary_clip_length(ID, code),
				func(code: int) -> float: return rig.retained_animation_time(ID, code))
			var calls := rig.calls.duplicate()
			trace.update(var_to_bytes([expected, calls]))
			for repeat in 2:
				rig.calls.clear()
				var result := Gait.request_rig(row, rig, ID)
				if var_to_bytes(result) != var_to_bytes(expected) or rig.calls != calls \
						or calls.is_empty() != (not row.active and not row.finished):
					push_error("Pose input mismatch %s %s %d" % [step, variant, repeat])
					rig.free()
					quit(1)
					return
				checked += 1
	rig.free()
	var digest := trace.finish().hex_encode()
	# Captured on ec9fc8b6 before the rig overload. Detect drift even when
	# both providers use the same request and produce matching results.
	if digest != "744824d818628cf4ab19301a5b57f3b5432df76066138ff8d0df51558d8ba0d4":
		push_error("Gait inputs or provider order changed " + digest)
		quit(1)
		return
	print("Live gait bytes and provider calls reproduced ", checked, " times")
	quit(0)
