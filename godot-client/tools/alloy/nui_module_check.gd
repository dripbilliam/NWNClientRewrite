extends SceneTree

# This process owns a fresh UI runtime. There is no gameplay or network input.
func _initialize() -> void:
	var problem := _run()
	if not problem.is_empty(): push_error(problem)
	else: print("Server NUI module inputs and native release verified")
	quit(0 if problem.is_empty() else 1)

func _run() -> String:
	if DisplayServer.get_name() != "headless" or OS.get_environment("NWNANALOG_ALLOY_OFFSCREEN_CHECK") != "1":
		return "The server NUI module check needs a dedicated offscreen process"
	var extension := "res://tools/alloy/alloy.gdextension"
	if not GDExtensionManager.is_extension_loaded(extension) and GDExtensionManager.load_extension(extension) != GDExtensionManager.LOAD_STATUS_OK:
		return "Cannot load the offscreen Alloy host"
	var args := OS.get_cmdline_user_args()
	if args.size() != 3: return "Expected the JUI, installation key and child input"
	if not OS.has_environment("NWNANALOG_NUI_TLK_42"): return "Missing installed TLK 42"
	return ClassDB.class_call_static(&"NwnAlloy", &"check_server_nui", args[0], args[1], args[2],
		OS.get_environment("NWNANALOG_NUI_TLK_42"), preload("res://tools/alloy/pre_main_keys.gd").WindowSource.new())
