extends SceneTree

func _initialize() -> void:
	const EXTENSION := "res://native/particle_kernel.gdextension"
	if not GDExtensionManager.is_extension_loaded(EXTENSION) \
			and GDExtensionManager.load_extension(EXTENSION) != GDExtensionManager.LOAD_STATUS_OK:
		push_error("Cannot load the native kernel")
		quit(1)
		return
	var history: Object = ClassDB.instantiate("NwnLightHistory")
	var request := {"enhanced":true, "request_stock_shadow_selection":true, "request_stock_shadow_build_flags":true}
	for op in [0,2]:
		var reply: Dictionary = history.call("dispatch", op, request)
		if reply.has("error") or reply.has("stock_shadow_selection_version") or reply.has("stock_shadow_build_flags_version"):
			push_error("old selector " + str(reply))
			quit(1)
			return
	var arm: Dictionary = history.call("dispatch", 5, {})
	if arm.get("error") != "Unknown native light history operation" or arm.has("armed"):
		push_error("retired operation " + str(arm))
		quit(1)
		return
	var close: Dictionary = history.call("dispatch", 8, {})
	if close.has("error"):
		push_error("release " + str(close))
		quit(1)
		return
	print("Native light history opened and released, retired shadow selection absent and operation 5 rejected")
	quit(0)
