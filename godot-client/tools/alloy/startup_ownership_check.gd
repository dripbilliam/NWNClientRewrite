extends SceneTree

const BACKEND := &"NwnAlloy"
const EXTENSION := "res://tools/alloy/alloy.gdextension"

func _start(lights: int) -> String:
	return ClassDB.class_call_static(BACKEND, &"start_offscreen_check", lights)

func _check_startup() -> String:
	if DisplayServer.get_name() != "headless" or OS.get_environment("NWNANALOG_ALLOY_OFFSCREEN_CHECK") != "1":
		return "Expected an isolated offscreen client"
	if not GDExtensionManager.is_extension_loaded(EXTENSION):
		if GDExtensionManager.load_extension(EXTENSION) != GDExtensionManager.LOAD_STATUS_OK:
			return "Could not load Alloy"
	# The first error occurs after claiming the owner, before device setup.
	# Repeat without shutdown. Only a successful start transfers ownership.
	for attempt in 2:
		var error := _start(-1)
		if not error.contains("ArgumentOutOfRangeException") or not error.contains("active"):
			return "Startup attempt %d leaked or lost its rejection. %s" % [attempt + 1, error]
	print("Alloy rejected both startup attempts and released ownership")
	if "--rejections-only" in OS.get_cmdline_user_args():
		for attempt in 2:
			var reply: String = ClassDB.class_call_static(BACKEND, &"shutdown")
			if not reply.is_empty(): return reply
		return ""
	var start := _start(0)
	if not start.is_empty(): return start
	var duplicate := _start(0)
	var retired: String = ClassDB.class_call_static(BACKEND, &"retire")
	var shutdown: String = ClassDB.class_call_static(BACKEND, &"shutdown")
	if not duplicate.contains("Invalid Alloy startup") or not retired.is_empty() or not shutdown.is_empty():
		return "Duplicate startup changed the running client " + str([duplicate, retired, shutdown])
	print("Alloy startup ownership verified")
	return ""

func _initialize() -> void:
	var issue := _check_startup()
	if not issue.is_empty(): push_error(issue)
	quit(0 if issue.is_empty() else 1)