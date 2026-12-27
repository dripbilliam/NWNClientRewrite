extends SceneTree

# Real installed cursor data and CX raster reader. No OS pointer or device.
const CursorWindow := preload("res://tools/alloy/cursor_window.gd")
var window_binding: CursorWindow
var arrows: Array = []

const Cursor := preload("res://systems/native_mouse_cursor.gd")
const Catalog := preload("res://systems/native_data/resource_catalog.gd")
const Policy := preload("res://systems/native_data/mouse_cursor.gd")

func _initialize() -> void:
	_run.call_deferred()

func _run() -> void:
	var pointer := Cursor.new()
	root.add_child(pointer)
	pointer.set_process(false)
	var problem: String = await _check(pointer)
	pointer.close()
	if pointer.installed or pointer.cx_visible or not pointer.jobs.is_empty() \
			or not pointer.images.is_empty() or not pointer.cursor_images.is_empty():
		problem += " retained pointer data"
	pointer.free()
	if window_binding != null:
		if not window_binding.close().is_empty(): problem += " cursor window release failed"
		if problem.is_empty(): problem = _reopen()
		window_binding = null
	if problem.is_empty(): print("CX installed cursor inputs and release verified")
	else: push_error(problem)
	quit(0 if problem.is_empty() else 1)

func _arrow(image: Image, shape: Input.CursorShape, hotspot: Vector2) -> void:
	if shape == Input.CURSOR_ARROW:
		arrows.append([image, hotspot])

func _reopen() -> String:
	var stale := window_binding.get_instance_id()
	window_binding = CursorWindow.new()
	window_binding.hardware_publisher = _arrow
	var error := window_binding.open()
	if not error.is_empty(): return error
	arrows.clear()
	if ClassDB.class_call_static(&"NwnAlloy", &"cursor_software", stale, 1) == "": return "Accepted retired window"
	if not window_binding.software(true): return "Rejected software cursor on reentry"
	var last := Image.create_empty(18, 18, false, Image.FORMAT_RGBA8)
	window_binding.set_shape(last, Input.CURSOR_ARROW, Vector2(3, 6))
	if arrows.size() != 1 or arrows[0][0].get_size() != Vector2i.ONE: return "Exposed hardware during hold"
	if not window_binding.software(false) or arrows.size() != 2 or arrows[1] != [last, Vector2(3, 6)]:
		return "Lost latest hardware image or hotspot"
	if not window_binding.software(true) or not window_binding.close().is_empty() or arrows.size() != 5 \
			or arrows[3] != [last, Vector2(3, 6)] or arrows[4][0] != null:
		return "Window close failed to release active CX hold and hardware shape"
	arrows.clear()
	if ClassDB.class_call_static(&"NwnAlloy", &"cursor_close", stale) == "": return "Accepted stale close"
	print("CX cursor window hardware=48 software=pickup hidden=held deferred=restored reentry=clean stale=refused")
	return ""

func _check(pointer: Cursor) -> String:
	if DisplayServer.get_name() != "headless": return "Expected isolated cursor check"
	var extension := "res://tools/alloy/alloy.gdextension"
	if not GDExtensionManager.is_extension_loaded(extension) and GDExtensionManager.load_extension(extension) != GDExtensionManager.LOAD_STATUS_OK:
		return "Cannot load CX cursor reader"
	if ClassDB.class_call_static(&"NwnAlloy", &"area_clock_version") == 18:
		window_binding = CursorWindow.new()
		window_binding.hardware_publisher = _arrow
		var error := window_binding.open()
		if not error.is_empty(): return error
		if CursorWindow.new().open().is_empty(): return "Accepted two cursor windows"
		if ClassDB.class_call_static(&"NwnAlloy", &"cursor_software", window_binding.get_instance_id(), 2) == "":
			return "Accepted invalid software mode"
		pointer.cursor_window = window_binding
	var catalog := Catalog.new()
	if not catalog.mount_install(OS.get_environment("NWNANALOG_CATALOG_TEST_INSTALL")): return catalog.failure
	catalog.build_resource_index()
	pointer.configure(null, catalog, "", true)
	pointer.ensure(1)
	var deadline := Time.get_ticks_msec() + 5000
	while not pointer.jobs.is_empty() and Time.get_ticks_msec() < deadline:
		await process_frame
	if not pointer.images.has(1) or pointer.cx_decoded != 1 or not pointer.failures.is_empty():
		return "Missing CX hardware decode " + str(pointer.failures)
	pointer.publish(Policy.selection(), false, 1.5)
	if not pointer.installed or pointer.cx_visible or not pointer.cursor_images.has("1:48") \
			or pointer.cursor_images["1:48"].get_size() != Vector2i(48, 48):
		return "Missing scaled hardware image"
	if window_binding != null and (arrows.size() != 1 or arrows[0][0] != pointer.cursor_images["1:48"]):
		return "Missing window hardware image"
	pointer.set_hardware_enabled(false)
	if pointer.installed or not pointer.images.is_empty() or not pointer.cursor_images.is_empty():
		return "CX software cursor retained hardware pixels"
	pointer.publish(Policy.selection(91, true), true, 1.0)
	pointer.anchor_software_pointer(Vector2(72, 96))
	if not pointer.cx_visible or pointer.cx_point != Vector2i(72, 96) or not pointer.cx_centered \
			or pointer.cx_resource != "gui_mp_pickupd" or pointer.get_child_count() != 1 \
			or not pointer.jobs.is_empty() or pointer.cx_decoded != 1:
		return "Pressed pickup cursor missing or created duplicate work"
	if window_binding != null and (arrows.size() != 3 or arrows[1][0] != null or arrows[2][0].get_size() != Vector2i.ONE):
		return "CX software mode did not hide the system pointer"
	pointer.set_publishing(false)
	if window_binding != null and (arrows.size() != 4 or arrows[3][0] != null):
		return "CX software hold survived suspension"
	arrows.clear()
	if pointer.installed or pointer.cx_visible or not pointer.cx_resource.is_empty() or pointer.software_anchor != null:
		return "Stale cursor on suspension"
	return ""
