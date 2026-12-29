extends SceneTree

const Session = preload("res://systems/native_data/session_catalog.gd")
const EXTENSION := "res://tools/alloy/alloy.gdextension"

func _initialize() -> void:
	call_deferred("_compile")

func _fail(reason: String) -> void:
	push_error(reason)
	quit(2)

func _compile() -> void:
	if DisplayServer.get_name() != "headless":
		_fail("Use the headless runtime for model compilation.")
		return
	var sources := {}
	for argument in OS.get_cmdline_user_args():
		if argument.begins_with("--sources="):
			var descriptor: Variant = JSON.parse_string(FileAccess.get_file_as_string(argument.trim_prefix("--sources=")))
			if not descriptor is Dictionary or not sources.is_empty():
				_fail("Supply a single session resource descriptor or installation.")
				return
			sources = descriptor
		elif argument.begins_with("--install="):
			if not sources.is_empty():
				_fail("Supply a single session resource descriptor or installation.")
				return
			sources = {"install": argument.trim_prefix("--install="), "language": "en"}
	if sources.has("recordedCatalog") or not sources.get("install") is String or str(sources.install).is_empty():
		_fail("Expected --install=<game directory> or --sources=<session resource JSON>.")
		return
	var mounted: Dictionary = Session.prepare(sources)
	if not str(mounted.get("error", "")).is_empty():
		_fail(str(mounted.error))
		return
	if not GDExtensionManager.is_extension_loaded(EXTENSION):
		if GDExtensionManager.load_extension(EXTENSION) != GDExtensionManager.LOAD_STATUS_OK:
			_fail("Could not load the Alloy extension.")
			return
	if not ClassDB.class_has_method(&"NwnAlloy", &"compile_catalog"):
		_fail("This client does not expose the CX model compiler.")
		return
	OS.set_environment("NWNANALOG_ALLOY_COMPILER", "1")
	var result: Variant = ClassDB.class_call_static(&"NwnAlloy", &"compile_catalog", mounted.catalog)
	OS.unset_environment("NWNANALOG_ALLOY_COMPILER")
	if result is int:
		quit(result)
	else:
		_fail(str(result))
