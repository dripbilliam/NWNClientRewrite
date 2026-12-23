extends SceneTree

const Focus := preload("res://systems/native_render/focus_lighting.gd")
const Lamp := preload("res://systems/native_render/model_point_light.gd")
const Report := preload("res://systems/native_render/native_feature_report.gd")

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	root.disable_3d = true
	var world := Node3D.new()
	world.set_meta(&"alloy_world_output", true)
	root.add_child(world)
	var focus := Focus.new()
	world.add_child(focus)
	focus.configure(world)
	var report := Report.new()
	var accepted := report.configure(OS.get_cmdline_user_args())
	var counters := Report.feature_totals()
	accepted = accepted and typeof(counters.get("available")) == TYPE_BOOL \
		and not report.resolved.has("light-input-registry") and not report.capabilities.has("light_input_registry") \
		and "_input_registry" not in focus and not focus.has_method("enable_history") \
		and not focus.has_method("input_registry_snapshot") and not focus.has_method("set_stock_full_light_sink")
	var lamp := Lamp.new()
	lamp.configure({"color":[0.75,0.5,0.25],"radius":4.0,"shadow":1})
	world.add_child(lamp)
	lamp.publish_native_light(Color.RED, 6.0, 0.0, 0.0, 1.0)
	var rows: Array = focus.particle_lighting().lights
	accepted = accepted and rows.size() == 1 and rows[0].color == [1.0, 0.0, 0.0] and rows[0].radius == 6.0 \
		and focus.members.has(lamp.get_instance_id()) and not lamp.is_class("Light3D") \
		and not lamp.has_method("get_rid") and world.find_children("*", "Light3D", true, false).is_empty()
	lamp.free()
	accepted = accepted and focus.members.is_empty() and focus.particle_lighting().lights.is_empty()
	focus.close()
	world.free()
	if not accepted:
		push_error("Unexpected light owner or startup receipt " + str(report.errors) + " counters=" + str(counters.keys()))
		quit(1)
		return
	print("Alloy client verified animated light facts without a Godot light or registry")
	quit(0)
