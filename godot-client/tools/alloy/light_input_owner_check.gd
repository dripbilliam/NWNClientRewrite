extends SceneTree

# The pinned client verifies the exact script before it can read a lamp.
const Focus := preload("res://systems/native_render/focus_lighting.gd")
const Lamp := preload("res://systems/native_render/model_point_light.gd")

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	root.disable_3d = true
	var world := Node3D.new()
	world.set_meta(&"alloy_world_output",true)
	root.add_child(world)
	var focus := Focus.new()
	world.add_child(focus)
	focus.configure(world)
	var owner = focus._input_registry
	var snapshot := focus.input_registry_snapshot()
	var accepted: bool = owner.typed_requested and snapshot.effective == "builtin" and snapshot.fallback == "none" \
		and snapshot.operations.polls == 0 and snapshot.counts.members == 0 and snapshot.typed_reader.get("plain_claims",0) >= 1 \
		and not focus.has_method("enable_history") and not focus.has_method("set_stock_full_light_sink") and "history" not in focus
	if accepted:
		var lamp := Lamp.new()
		lamp.configure({"color":[0.75,0.5,0.25],"radius":4.0,"shadow":1})
		world.add_child(lamp)
		var live := focus.input_registry_snapshot()
		accepted = live.counts.members == 1 and live.operations.registered == 1 and live.operations.polls == 0 \
			and focus.members.has(lamp.get_instance_id()) and not lamp.shadow_enabled and not lamp.has_meta("native_shadow_requested")
		lamp.free()
		var retired := focus.input_registry_snapshot()
		accepted = accepted and retired.counts.members == 0 and retired.operations.erased == 1 \
			and retired.operations.polls == 0 and retired.operations.errors == 0 and focus.members.is_empty()
	focus.close()
	world.free()
	if not accepted or owner.native != null or not owner.closed:
		push_error("Light reader ownership or teardown failed")
		quit(1)
		return
	print("Alloy client light reader accepted the current writer and released it")
	quit(0)
