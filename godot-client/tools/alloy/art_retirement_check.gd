extends SceneTree

# Isolated, data-only regression for removing the desktop icon renderer.
const Catalog = preload("res://systems/native_data/resource_catalog.gd")
const Prework = preload("res://systems/native_asset_prework.gd")
const Store = preload("res://systems/native_data/prework_store.gd")
var catalog := Catalog.new()
var work := Prework.new()
var directory := ""
var failures: Array[String] = []

func _initialize() -> void:
	call_deferred("_run")

func _prepare(cancel: bool) -> Dictionary:
	Store.forget(catalog)
	if not work.start(catalog, directory, false):
		failures.append("Could not start model preparation " + work.state.message)
		return {}
	if cancel: work.cancel()
	var deadline := Time.get_ticks_msec() + 20000
	while work.state.active and Time.get_ticks_msec() < deadline:
		await process_frame
	if work.state.active or work.inflight() or work.service != null:
		failures.append("Preparation did not release its workers")
		work.close()
	return work.state.duplicate(true)

func _run() -> void:
	root.add_child(work)
	if not catalog.mount_install(OS.get_environment("NWNANALOG_CATALOG_TEST_INSTALL")):
		print("Missing installation ", catalog.failure)
		quit(2)
		return
	if catalog.has_method("ui_asset_owner") or "icons" in work or "packet_files" in work:
		failures.append("Retired icon owner or capture queue")
	var scratch := DirAccess.create_temp("alloy-art-retirement")
	if scratch == null:
		quit(2)
		return
	directory = scratch.get_current_dir()
	work.set_workers(1)
	for model in ["ctl_btn_x", "gui_icon_1x1m"]:
		work.extra_variants.append({"name":model, "type":2002, "decoder":"static-model", "options":{}})
	var cold := await _prepare(false)
	var warm := await _prepare(false)
	var stopped := await _prepare(true)
	if cold.get("saved") != 2 or cold.get("total") != 2 or cold.get("failed") != 0:
		failures.append("Cold " + str(cold))
	if warm.get("reused") != 2 or warm.get("total") != 2 or warm.get("failed") != 0:
		failures.append("Warm " + str(warm))
	if stopped.get("completed") != 1 or stopped.get("reused") != 1 or stopped.get("failed") != 0:
		failures.append("Cancellation " + str(stopped))
	Store.forget(catalog)
	work.close()
	work.free()
	catalog.invalidate()
	if failures.is_empty():
		print("Installed model prework saved two, reused two, cancelled after one. No icon renderer.")
	else:
		print(failures)
	quit(0 if failures.is_empty() else 1)
