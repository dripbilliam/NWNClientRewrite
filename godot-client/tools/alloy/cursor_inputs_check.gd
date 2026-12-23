extends SceneTree

# Real installed cursor data and CX raster reader. No OS pointer or device.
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
	if problem.is_empty(): print("CX installed cursor inputs and release verified")
	else: push_error(problem)
	quit(0 if problem.is_empty() else 1)

func _check(pointer: Cursor) -> String:
	if DisplayServer.get_name() != "headless": return "Expected isolated cursor check"
	var extension := "res://tools/alloy/alloy.gdextension"
	if not GDExtensionManager.is_extension_loaded(extension) and GDExtensionManager.load_extension(extension) != GDExtensionManager.LOAD_STATUS_OK:
		return "Cannot load CX cursor reader"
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
	pointer.set_hardware_enabled(false)
	if pointer.installed or not pointer.images.is_empty() or not pointer.cursor_images.is_empty():
		return "CX software cursor retained hardware pixels"
	pointer.publish(Policy.selection(91, true), true, 1.0)
	pointer.anchor_software_pointer(Vector2(72, 96))
	if not pointer.cx_visible or pointer.cx_point != Vector2i(72, 96) or not pointer.cx_centered \
			or pointer.cx_resource != "gui_mp_pickupd" or pointer.get_child_count() != 1 \
			or not pointer.jobs.is_empty() or pointer.cx_decoded != 1:
		return "Pressed pickup cursor missing or created duplicate work"
	pointer.set_publishing(false)
	if pointer.installed or pointer.cx_visible or not pointer.cx_resource.is_empty() or pointer.software_anchor != null:
		return "Stale cursor on suspension"
	return ""
