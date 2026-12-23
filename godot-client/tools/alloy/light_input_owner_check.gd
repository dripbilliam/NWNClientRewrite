extends SceneTree

# The pinned client verifies the exact script before it can read a lamp.
const Registry := preload("res://systems/native_render/native_light_input_registry.gd")

func _initialize() -> void:
	var owner := Registry.new()
	if not owner.configure(OS.get_cmdline_user_args()):
		push_error(owner.failure)
		owner.close()
		quit(1)
		return
	var snapshot := owner.snapshot()
	var accepted: bool = owner.typed_requested and snapshot.effective == "builtin" and snapshot.fallback == "none" \
		and snapshot.operations.polls == 0 and snapshot.counts.members == 0 and not snapshot.typed_reader.has("error")
	owner.close()
	if not accepted or owner.native != null or not owner.closed:
		push_error("Light reader ownership or teardown failed")
		quit(1)
		return
	print("Alloy client light reader accepted the current writer and released it")
	quit(0)
